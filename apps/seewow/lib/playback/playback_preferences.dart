import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../sources/native_bridge.dart';
import 'audio_enhancement.dart';
import 'decoder_config.dart';
import 'sensitive_content.dart';
import 'video_look.dart';

enum EntranceStyle { disc, spotlight, none }

class PlaybackPreferences extends ChangeNotifier {
  static final I = PlaybackPreferences();
  EntranceStyle entrance = EntranceStyle.disc;
  bool fullscreen = true, background = false, meter = true;
  bool sensitiveScan = false;
  String sensitiveEndpoint = '';

  /// 解码核心、线程数、GPU 纹理渲染、渲染性能档位与音画延迟微调（毫秒）。
  HwdecMode hwdec = HwdecMode.auto;
  int decoderThreads = 0; // 0 = 自动按 CPU 核心数安全分配
  bool gpuRender = true;
  PerformanceMode performance = PerformanceMode.auto;
  int audioDelayMs = 0;

  /// The picture look last chosen on the console, as a [VideoLook] id.
  String look = VideoLook.native.id;

  /// 音效 / 音调 / 画质增强（见 audio_enhancement.dart），跨重启记忆。
  EqPreset eq = EqPreset.off;
  int semitones = 0;
  ScaleQuality scale = ScaleQuality.standard;
  Sharpen sharpen = Sharpen.off;
  Deband deband = Deband.off;
  static const key = 'playback.preferences';
  Future<void> load() async {
    try {
      final raw = await NativeBridge.secretRead(key);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      entrance =
          EntranceStyle.values
              .where((s) => s.name == j['entrance'])
              .firstOrNull ??
          EntranceStyle.disc;
      fullscreen = j['fullscreen'] != false;
      background = j['background'] == true;
      meter = j['meter'] != false;
      sensitiveEndpoint = j['sensitiveEndpoint'] as String? ?? '';
      sensitiveScan = j['sensitiveScan'] == true;
      look = VideoLook.byId(j['look'] as String?).id;
      eq = EqPreset.values
          .where((v) => v.name == j['eq'])
          .firstOrNull ??
          EqPreset.off;
      semitones = (j['semitones'] as num? ?? 0).clamp(-6, 6).toInt();
      scale = ScaleQuality.values
          .where((v) => v.name == j['scale'])
          .firstOrNull ??
          ScaleQuality.standard;
      sharpen = Sharpen.values
          .where((v) => v.name == j['sharpen'])
          .firstOrNull ??
          Sharpen.off;
      deband = Deband.values
          .where((v) => v.name == j['deband'])
          .firstOrNull ??
          Deband.off;
      hwdec = DecoderConfig.normalizeHwdec(
        HwdecMode.values
                .where((v) => v.name == j['hwdec'])
                .firstOrNull ??
            HwdecMode.auto,
      );
      decoderThreads = (j['decoderThreads'] as num? ?? 0).clamp(0, 32).toInt();
      gpuRender = j['gpuRender'] != false;
      performance = PerformanceMode.values
          .where((v) => v.name == j['performance'])
          .firstOrNull ??
          PerformanceMode.auto;
      audioDelayMs = (j['audioDelayMs'] as num? ?? 0).clamp(-2000, 2000).toInt();
      if (sensitiveScan) {
        try {
          SensitiveContentClient.validateEndpoint(sensitiveEndpoint);
        } catch (_) {
          sensitiveScan = false;
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Map<String, Object?> _encode({
    required EntranceStyle entrance,
    required bool fullscreen,
    required bool background,
    required bool meter,
    required bool sensitiveScan,
    required String sensitiveEndpoint,
  }) => {
    'entrance': entrance.name,
    'fullscreen': fullscreen,
    'background': background,
    'meter': meter,
    'sensitiveScan': sensitiveScan,
    'sensitiveEndpoint': sensitiveEndpoint.trim(),
    'look': look,
    'eq': eq.name,
    'semitones': semitones,
    'scale': scale.name,
    'sharpen': sharpen.name,
    'deband': deband.name,
    'hwdec': hwdec.name,
    'decoderThreads': decoderThreads,
    'gpuRender': gpuRender,
    'performance': performance.name,
    'audioDelayMs': audioDelayMs,
  };

  /// 更新解码核心 / 线程 / 渲染性能 / 音画同步偏移，立即通知界面并持久化。
  Future<void> setDecoder({
    HwdecMode? hwdecMode,
    int? threads,
    bool? gpuRendering,
    PerformanceMode? performanceMode,
    int? delayMs,
  }) async {
    if (hwdecMode != null) hwdec = DecoderConfig.normalizeHwdec(hwdecMode);
    if (threads != null) decoderThreads = threads.clamp(0, 32);
    if (gpuRendering != null) gpuRender = gpuRendering;
    if (performanceMode != null) performance = performanceMode;
    if (delayMs != null) audioDelayMs = delayMs.clamp(-2000, 2000);
    notifyListeners();
    await _persist();
  }

  /// Remembers a look without touching the other playback switches. The console
  /// calls this the moment a chip is tapped, so the choice survives a restart
  /// even if the settings sheet is never opened.
  Future<void> setLook(String id) async {
    final next = VideoLook.byId(id).id;
    if (next == look) return;
    look = next;
    await _persist();
  }

  /// 音效 / 音调 / 画质的任一变化：改字段 → 持久化 → 通知控制台应用。
  Future<void> setEnhancement({
    EqPreset? eqPreset,
    int? pitch,
    ScaleQuality? scaleQuality,
    Sharpen? sharpenLevel,
    Deband? debandLevel,
  }) async {
    if (eqPreset != null) eq = eqPreset;
    if (pitch != null) semitones = pitch.clamp(-6, 6);
    if (scaleQuality != null) scale = scaleQuality;
    if (sharpenLevel != null) sharpen = sharpenLevel;
    if (debandLevel != null) deband = debandLevel;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    notifyListeners();
    try {
      await NativeBridge.secretWrite(
        key,
        jsonEncode(
          _encode(
            entrance: entrance,
            fullscreen: fullscreen,
            background: background,
            meter: meter,
            sensitiveScan: sensitiveScan,
            sensitiveEndpoint: sensitiveEndpoint,
          ),
        ),
      );
    } catch (_) {
      // A look still applies for this session when the platform store is not
      // there (desktop without the native bridge, tests). It just will not be
      // remembered, and the console must never fail because of that.
    }
  }

  Future<void> save({
    required EntranceStyle entrance,
    required bool fullscreen,
    required bool background,
    required bool meter,
    bool sensitiveScan = false,
    String sensitiveEndpoint = '',
    HwdecMode? hwdec,
    int? decoderThreads,
    bool? gpuRender,
    PerformanceMode? performance,
    int? audioDelayMs,
  }) async {
    if (sensitiveScan) {
      SensitiveContentClient.validateEndpoint(sensitiveEndpoint);
    }
    final nextHwdec = DecoderConfig.normalizeHwdec(hwdec ?? this.hwdec);
    final nextThreads = (decoderThreads ?? this.decoderThreads).clamp(0, 32);
    final nextGpuRender = gpuRender ?? this.gpuRender;
    final nextPerf = performance ?? this.performance;
    final nextDelay = (audioDelayMs ?? this.audioDelayMs).clamp(-2000, 2000);
    this.hwdec = nextHwdec;
    this.decoderThreads = nextThreads;
    this.gpuRender = nextGpuRender;
    this.performance = nextPerf;
    this.audioDelayMs = nextDelay;
    await NativeBridge.secretWrite(
      key,
      jsonEncode(
        _encode(
          entrance: entrance,
          fullscreen: fullscreen,
          background: background,
          meter: meter,
          sensitiveScan: sensitiveScan,
          sensitiveEndpoint: sensitiveEndpoint,
        ),
      ),
    );
    this.entrance = entrance;
    this.fullscreen = fullscreen;
    this.background = background;
    this.meter = meter;
    this.sensitiveScan = sensitiveScan;
    this.sensitiveEndpoint = sensitiveEndpoint.trim();
    notifyListeners();
  }
}

class AbLoop {
  double? a, b;
  bool get enabled => a != null && b != null;
  String mark(double seconds) {
    if (!seconds.isFinite || seconds < 0) {
      throw const FormatException('当前播放时间无效');
    }
    if (a == null || enabled) {
      a = seconds;
      b = null;
      return '已标记 A 点';
    }
    if (seconds - a! < .5) throw const FormatException('B 点需在 A 点之后至少 0.5 秒');
    b = seconds;
    return 'AB 循环已开启';
  }

  void clear() {
    a = null;
    b = null;
  }
}

double? normalizedLoudness(String value, {double volume = 100}) {
  if (value == '-inf') return 0;
  final db = double.tryParse(value);
  if (db == null || !db.isFinite) return null;
  return ((db + 60) / 60).clamp(0.0, 1.0) * (volume / 100).clamp(0.0, 1.0);
}

String playbackTime(double seconds) {
  final total = seconds.isFinite ? seconds.round().clamp(0, 359999) : 0;
  final h = total ~/ 3600, m = total ~/ 60 % 60, s = total % 60;
  return '${h > 0 ? '$h:' : ''}${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}
