import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import '../sources/native_bridge.dart';

/// 窗口几何：解析与校验全是纯逻辑，测试直接打这里；真窗口的读写在
/// [WindowState] 里。
class WindowGeometry {
  const WindowGeometry({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left, top, width, height;

  Rect get rect => Rect.fromLTWH(left, top, width, height);

  /// 低于这个尺寸的窗口连侧栏都摆不下，多半是被别的窗口挤过——不认。
  static const minWidth = 360.0, minHeight = 360.0;
  static const maxSide = 12000.0, maxOffset = 30000.0;

  static WindowGeometry? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final geometry = WindowGeometry(
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
      );
      final values = [
        geometry.left,
        geometry.top,
        geometry.width,
        geometry.height,
      ];
      if (values.any((v) => !v.isFinite)) return null;
      if (geometry.width < minWidth || geometry.height < minHeight) {
        return null;
      }
      if (geometry.width > maxSide || geometry.height > maxSide) return null;
      if (geometry.left.abs() > maxOffset || geometry.top.abs() > maxOffset) {
        return null;
      }
      return geometry;
    } catch (_) {
      return null;
    }
  }

  static String encode(Rect rect) => jsonEncode({
    'left': rect.left,
    'top': rect.top,
    'width': rect.width,
    'height': rect.height,
  });

  /// 窗口在不在某块屏幕的可见区里（至少露出 120×80）。
  ///
  /// 换过显示器、拔过扩展屏之后，旧坐标会把窗口整个放到屏幕外——用户连拖都
  /// 拖不回来。这种情况下宁可丢掉位置只留尺寸。
  static bool visibleOn(WindowGeometry geometry, Iterable<Rect> screens) {
    for (final screen in screens) {
      final overlap = screen.intersect(geometry.rect);
      if (!overlap.isEmpty && overlap.width >= 120 && overlap.height >= 80) {
        return true;
      }
    }
    return false;
  }
}

/// 记住窗口的位置与尺寸，下次启动落回原处。
///
/// 桌面三端原本都不记：macOS 每次启动强制居中，Windows / Linux 固定
/// 1280×720。这里在启动时把上次的矩形设回去，用户移动或缩放时防抖落盘。
class WindowState with WindowListener {
  static final WindowState instance = WindowState();

  static const key = 'window.bounds';

  static bool get desktop =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  Timer? _debounce;
  DateTime? _lastApply;
  bool _fullscreen = false;
  bool _touched = false;
  bool _started = false;

  /// 启动时调用一次。必须在 `runApp` 之前：`ensureInitialized` 要先于首帧。
  Future<void> start() async {
    if (!desktop || _started) return;
    _started = true;
    try {
      await windowManager.ensureInitialized();
      windowManager.addListener(this);
      final saved = WindowGeometry.parse(await NativeBridge.secretRead(key));
      if (saved == null) return;
      await _apply(saved);
      // 宿主可能在我们之后又动一次窗口（macOS 的 awakeFromNib 里就有一趟异步
      // 居中）。首帧之后再落一次，前提是用户还没自己动过窗口。
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_reapply(saved)),
      );
    } catch (_) {
      // 窗口记忆只是手感，桥接不可用时照常启动。
    }
  }

  Future<void> _reapply(WindowGeometry saved) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (_touched || _fullscreen) return;
    await _apply(saved);
  }

  Future<void> _apply(WindowGeometry geometry) async {
    try {
      final screens = await _screens();
      if (screens.isNotEmpty && !WindowGeometry.visibleOn(geometry, screens)) {
        // 位置已经不在任何一块屏幕上了：只留尺寸，让系统自己摆。
        final primary = screens.first;
        await windowManager.setSize(Size(geometry.width, geometry.height));
        await windowManager.setPosition(
          Offset(
            primary.left + (primary.width - geometry.width) / 2,
            primary.top + (primary.height - geometry.height) / 2,
          ),
        );
      } else {
        await windowManager.setBounds(geometry.rect);
      }
      _lastApply = DateTime.now();
    } catch (_) {}
  }

  Future<List<Rect>> _screens() async {
    try {
      final displays = await screenRetriever.getAllDisplays();
      return [
        for (final display in displays)
          if (display.visiblePosition != null && display.visibleSize != null)
            Rect.fromLTWH(
              display.visiblePosition!.dx,
              display.visiblePosition!.dy,
              display.visibleSize!.width,
              display.visibleSize!.height,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  void _scheduleSave() {
    if (_lastApply != null &&
        DateTime.now().difference(_lastApply!) <
            const Duration(milliseconds: 800)) {
      return; // 这次位移是我们自己设回去的，不是用户动的。
    }
    _touched = true;
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_flush()),
    );
  }

  Future<void> _flush() async {
    _debounce = null;
    if (_fullscreen) return;
    try {
      // 全屏与置顶小窗（播放器的 mini 形态）都不是用户摆的窗口，不记。
      if (await windowManager.isFullScreen()) return;
      if (await windowManager.isAlwaysOnTop()) return;
      if (await windowManager.isMinimized()) return;
      final bounds = await windowManager.getBounds();
      await NativeBridge.secretWrite(key, WindowGeometry.encode(bounds));
    } catch (_) {}
  }

  @override
  void onWindowMove() => _scheduleSave();

  @override
  void onWindowResize() => _scheduleSave();

  @override
  void onWindowEnterFullScreen() {
    _fullscreen = true;
    _debounce?.cancel();
  }

  @override
  void onWindowLeaveFullScreen() => _fullscreen = false;
}
