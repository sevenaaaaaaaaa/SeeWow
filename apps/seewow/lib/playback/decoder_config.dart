import 'dart:io';

import 'package:media_kit_video/media_kit_video.dart';

/// 界面渲染性能模式。
///
/// Windows 平台（尤其 Intel 10 代左右低压 U + UHD/Iris 核显）上 Flutter 走
/// Skia + ANGLE (D3D11)，多处全局 `BackdropFilter` / 大图高斯模糊 / 胶片颗粒
/// 与高频后台重绘会直接拖垮首帧与全屏视频合成。
/// - `auto`：Windows 默认自动启用轻量流畅渲染，macOS / iOS 保持完整特效。
/// - `smooth`：强制轻量流畅（禁用全局模糊与颗粒，收紧图片解码尺寸，优先帧率）。
/// - `quality`：强制完整特效（恢复全部玻璃模糊与高细节缩放）。
enum PerformanceMode { auto, smooth, quality }

extension PerformanceModeLabel on PerformanceMode {
  String get label => switch (this) {
    PerformanceMode.auto => Platform.isWindows
        ? '自动（Windows 集显优化）'
        : Platform.isMacOS
        ? '自动（Mac 保留完整特效）'
        : '自动',
    PerformanceMode.smooth => '流畅节能（低压 CPU / 核显推荐）',
    PerformanceMode.quality => '完整特效（独显 / 高配）',
  };

  String get shortLabel => switch (this) {
    PerformanceMode.auto => '自动',
    PerformanceMode.smooth => '流畅节能',
    PerformanceMode.quality => '完整特效',
  };
}

/// 视频硬件解码核心选择。
///
/// 以前未显式配置 `--hwdec`，`media_kit` 默认使用 `auto`：在 Windows ANGLE
/// (D3D11-on-EGL) + Intel 10 代核显上极易出现零拷贝互操作阻塞或静默回落软解，
/// 全屏切分辨率时直接造成画面落后音频（音画不同步）。
enum HwdecMode {
  auto,
  d3d11vaCopy,
  d3d11va,
  dxva2Copy,
  videotoolbox,
  videotoolboxCopy,
  software,
}

extension HwdecModeLabel on HwdecMode {
  String get label => switch (this) {
    HwdecMode.auto => '智能硬解（推荐 · 自动选最稳硬解）',
    HwdecMode.d3d11vaCopy => 'D3D11VA 硬解拷贝（Intel 核显最稳）',
    HwdecMode.d3d11va => 'D3D11VA 直通硬解（零拷贝最低 CPU）',
    HwdecMode.dxva2Copy => 'DXVA2 兼容硬解（旧驱动 / 老核显）',
    HwdecMode.videotoolbox => 'VideoToolbox 直通硬解（Apple 芯片 / Intel Mac 推荐）',
    HwdecMode.videotoolboxCopy => 'VideoToolbox 硬解拷贝（兼容性 / 旧设备）',
    HwdecMode.software => 'CPU 多线程软解（不依赖显卡驱动）',
  };

  String get shortLabel => switch (this) {
    HwdecMode.auto => '智能硬解',
    HwdecMode.d3d11vaCopy => 'D3D11VA 拷贝',
    HwdecMode.d3d11va => 'D3D11VA 直通',
    HwdecMode.dxva2Copy => 'DXVA2 兼容',
    HwdecMode.videotoolbox => 'VideoToolbox 直通',
    HwdecMode.videotoolboxCopy => 'VideoToolbox 拷贝',
    HwdecMode.software => 'CPU 软解',
  };
}

/// 可选的解码线程数：0 表示按本机 CPU 逻辑核心数自动分配安全上限。
const List<int> kDecoderThreadOptions = [0, 2, 4, 6, 8];

/// 跨平台解码与同步策略纯逻辑，方便单测与播放器共享。
class DecoderConfig {
  const DecoderConfig._();

  /// 当前平台 + 性能档位下，是否启用轻量流畅渲染。
  static bool useLiteVisuals(
    PerformanceMode mode, {
    bool? isWindows,
  }) => switch (mode) {
    PerformanceMode.smooth => true,
    PerformanceMode.quality => false,
    PerformanceMode.auto => isWindows ?? Platform.isWindows,
  };

  /// 当前平台真正可选的解码核心列表：Windows 展示 D3D11VA / DXVA2，
  /// macOS / iOS 展示 VideoToolbox，Linux / Android 只保留自动与软解。
  static List<HwdecMode> availableHwdecModes({
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
  }) {
    final win = isWindows ?? Platform.isWindows;
    if (win) {
      return const [
        HwdecMode.auto,
        HwdecMode.d3d11vaCopy,
        HwdecMode.d3d11va,
        HwdecMode.dxva2Copy,
        HwdecMode.software,
      ];
    }
    final apple = (isMacOS ?? Platform.isMacOS) || (isIOS ?? Platform.isIOS);
    if (apple) {
      return const [
        HwdecMode.auto,
        HwdecMode.videotoolbox,
        HwdecMode.videotoolboxCopy,
        HwdecMode.software,
      ];
    }
    return const [HwdecMode.auto, HwdecMode.software];
  }

  /// 把旧配置或其他平台的选项收敛到当前平台可用的解码核心。
  static HwdecMode normalizeHwdec(
    HwdecMode mode, {
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
  }) {
    final available = availableHwdecModes(
      isWindows: isWindows,
      isMacOS: isMacOS,
      isIOS: isIOS,
    );
    return available.contains(mode) ? mode : HwdecMode.auto;
  }

  /// 解析交给 libmpv 的 `--hwdec` 字符串。
  static String resolveHwdec(
    HwdecMode mode, {
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    bool? isLinux,
    bool? isAndroid,
  }) {
    final win = isWindows ?? Platform.isWindows;
    final mac = isMacOS ?? Platform.isMacOS;
    final ios = isIOS ?? Platform.isIOS;
    final linux = isLinux ?? Platform.isLinux;
    final android = isAndroid ?? Platform.isAndroid;

    return switch (mode) {
      HwdecMode.software => 'no',
      HwdecMode.d3d11vaCopy => win ? 'd3d11va-copy,auto-copy' : 'auto-copy',
      HwdecMode.d3d11va => win ? 'd3d11va,d3d11va-copy' : 'auto-safe',
      HwdecMode.dxva2Copy => win ? 'dxva2-copy,d3d11va-copy' : 'auto-copy',
      HwdecMode.videotoolbox =>
        (mac || ios) ? 'videotoolbox,auto-safe' : 'auto-safe',
      HwdecMode.videotoolboxCopy =>
        (mac || ios) ? 'videotoolbox-copy,auto-copy' : 'auto-copy',
      HwdecMode.auto =>
        win
            // Windows ANGLE 纹理链路下，`d3d11va-copy` 走 Intel QSV/NVIDIA/AMD
            // 硬件解码且避免零拷贝 EGL 互操作锁死；失败时自动降级 dxva2-copy。
            ? 'd3d11va-copy,dxva2-copy,auto-copy'
            : (mac || ios)
            ? 'videotoolbox,auto-safe'
            : linux
            ? 'vaapi-copy,auto-copy'
            : android
            ? 'mediacodec-copy,auto-safe'
            : 'auto-safe',
    };
  }

  /// 解析实际分配给 ffmpeg/libmpv 解码器的线程数 (`vd-lavc-threads`)。
  ///
  /// 低压 4 核 8 线程 CPU 如果把线程数放任为 0/16，软解兜底或高码率片段会直接
  /// 吃满全部逻辑核，饿死 Flutter UI 渲染与音频输出线程导致卡顿和音画漂移。
  /// 自动策略：至少 2 核、预留 2 个线程给 UI/系统/音频、上限 6 核。
  static int resolveThreads(int configured, {int? cpuCount}) {
    final cpus = (cpuCount ?? Platform.numberOfProcessors).clamp(1, 64);
    if (configured > 0) return configured.clamp(1, cpus);
    if (cpus <= 2) return 2;
    return (cpus - 2).clamp(2, 6);
  }

  /// 生成传给 `media_kit_video` [VideoController] 的配置。
  static VideoControllerConfiguration videoControllerConfig({
    required HwdecMode hwdec,
    required bool gpuRender,
    bool? isWindows,
  }) => VideoControllerConfiguration(
    hwdec: resolveHwdec(hwdec, isWindows: isWindows),
    enableHardwareAcceleration: gpuRender,
  );

  /// 生成开片前写入 libmpv 的关键解码与音画同步属性表。
  static Map<String, String> mpvProperties({
    required HwdecMode hwdec,
    required int threads,
    required PerformanceMode performance,
    int audioDelayMs = 0,
    bool highScale = false,
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    int? cpuCount,
  }) {
    final lite = useLiteVisuals(performance, isWindows: isWindows);
    final resolvedHwdec = resolveHwdec(
      hwdec,
      isWindows: isWindows,
      isMacOS: isMacOS,
      isIOS: isIOS,
    );
    final resolvedThreads = resolveThreads(threads, cpuCount: cpuCount);
    final delaySec = (audioDelayMs.clamp(-2000, 2000) / 1000.0)
        .toStringAsFixed(3);

    return {
      'hwdec': resolvedHwdec,
      // H.264 / HEVC / VP9 / AV1 全部放行硬解，不让 10-bit HEVC 静默落回软解。
      'hwdec-codecs': 'all',
      'vd-lavc-threads': '$resolvedThreads',
      // 流畅模式放开快速解码，显著降低低压 U 的单帧解码抖动。
      'vd-lavc-fast': lite ? 'yes' : 'no',
      // 以音频时钟为主同步基准 + 开启丢帧与漂移平滑修正，杜绝全屏切换后永久音画错位。
      'video-sync': 'audio',
      'framedrop': lite ? 'decoder+vo' : 'vo',
      'autosync': '30',
      'hr-seek': 'yes',
      'hr-seek-framedrop': 'yes',
      'audio-delay': delaySec,
      // 核显/流畅模式默认用轻量双线性缩放，避免默认高开销着色器拖慢 1080p/4K 全屏。
      if (!highScale && lite) 'scale': 'bilinear',
      if (!highScale && lite) 'dscale': 'bilinear',
      if (!highScale && lite) 'cscale': 'bilinear',
    };
  }

  /// 把 libmpv 返回的 `hwdec-current` 格式化为玩家易读的短标签。
  static String formatActiveDecoder(String? hwdecCurrent, int threads) {
    final raw = (hwdecCurrent ?? '').trim().toLowerCase();
    if (raw.isEmpty || raw == 'no' || raw == 'none') {
      return 'SW · $threads核';
    }
    return raw.toUpperCase();
  }
}
