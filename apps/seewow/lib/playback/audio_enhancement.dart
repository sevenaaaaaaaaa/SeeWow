import 'dart:math' as math;

/// 播放器的音效、音调与画质增强：全部走 mpv 内建能力，不引第三方库、
/// 不下载外部文件。
///
/// - 均衡器：ffmpeg 内建 equalizer 滤镜（任何发行版都有）。
/// - 移调：asetrate 变基频 → aresample 回原采样率 → atempo 补时长，
///   变音高不变速度；三个都是 ffmpeg 核心滤镜。
/// - 画质：高质量缩放核 + 抗带状 + CAS 锐化（ffmpeg 内建 cas 滤镜）。
///   模型级超分（Anime4K / FSRCNNX）需要外部 glsl 着色器文件，
///   作为后续可下载项，不在本轮冒充。
enum EqPreset { off, voice, cinema, bass, music }

extension EqPresetLabel on EqPreset {
  String get label => switch (this) {
    EqPreset.off => '关闭',
    EqPreset.voice => '人声',
    EqPreset.cinema => '影院',
    EqPreset.bass => '重低音',
    EqPreset.music => '音乐',
  };
}

/// 各预设的均衡器链（f=中心频率 g=增益 dB）。
String eqChain(EqPreset preset) => switch (preset) {
  EqPreset.off => '',
  EqPreset.voice =>
    'equalizer=f=140:t=q:w=1:g=-3,'
    'equalizer=f=1200:t=q:w=1.4:g=3,'
    'equalizer=f=4800:t=q:w=1.4:g=2,'
    'equalizer=f=9000:t=q:w=1:g=-2',
  EqPreset.cinema =>
    'equalizer=f=60:t=q:w=1:g=4,'
    'equalizer=f=350:t=q:w=1.2:g=-1.5,'
    'equalizer=f=10000:t=q:w=1:g=1.5',
  EqPreset.bass =>
    'equalizer=f=80:t=q:w=1:g=6,'
    'equalizer=f=160:t=q:w=1:g=3,'
    'equalizer=f=6000:t=q:w=1.4:g=-1',
  EqPreset.music =>
    'equalizer=f=100:t=q:w=1:g=2,'
    'equalizer=f=300:t=q:w=1:g=-1,'
    'equalizer=f=4200:t=q:w=1.4:g=2',
};

/// 半音数 → 频率倍率（+12 半音 = 一倍）。
double pitchRatio(int semitones) => math.pow(2, semitones / 12).toDouble();

/// 移调 af 链。拿不到采样率（音频还没起来）时返回空串，调用方在
/// 播放起来之后再补一次。
String pitchChain(int semitones, int? sampleRate) {
  if (semitones == 0) return '';
  if (sampleRate == null || sampleRate < 8000) return '';
  final ratio = pitchRatio(semitones);
  final shifted = (sampleRate * ratio).round();
  final tempo = (1 / ratio).toStringAsFixed(4);
  // atempo 只认 0.5–100：±6 半音对应 0.63–1.59，安全。
  return 'asetrate=$shifted,aresample=$sampleRate,atempo=$tempo';
}

/// 合成完整 af 串：EQ 与移调任一为空则跳过对应段；都空返回空串
/// （空串时调用方直接清掉 af，恢复原声）。
String buildAf(EqPreset preset, int semitones, int? sampleRate) {
  final parts = <String>[
    if (eqChain(preset).isNotEmpty) eqChain(preset),
    if (pitchChain(semitones, sampleRate).isNotEmpty)
      pitchChain(semitones, sampleRate),
  ];
  return parts.join(',');
}

enum ScaleQuality { standard, high }

extension ScaleQualityLabel on ScaleQuality {
  String get label => switch (this) {
    ScaleQuality.standard => '标准',
    ScaleQuality.high => '高细节',
  };
}

/// 高细节 = ewa_lanczossharp：把低分辨率源放大时边缘更实、更少糊；
/// mpv 无此核时自动回落默认，不会出错。
String? scaleValue(ScaleQuality quality) =>
    quality == ScaleQuality.high ? 'ewa_lanczossharp' : null;

enum Sharpen { off, light, strong }

extension SharpenLabel on Sharpen {
  String get label => switch (this) {
    Sharpen.off => '关闭',
    Sharpen.light => '轻锐化',
    Sharpen.strong => '强锐化',
  };
}

/// CAS 锐化（对比度自适应，ffmpeg 内建 cas 滤镜）：把模糊的画面收边，
/// 不放大分辨率——那一步交给高质量缩放核。
String? sharpenVf(Sharpen sharpen) => switch (sharpen) {
  Sharpen.off => null,
  Sharpen.light => 'cas=0.4',
  Sharpen.strong => 'cas=0.9',
};

enum Deband { off, on }

extension DebandLabel on Deband {
  String get label => switch (this) {
    Deband.off => '关闭',
    Deband.on => '开启',
  };
}

/// 抗带状（暗场渐变处的色带）。
String? debandValue(Deband deband) => deband == Deband.on ? 'yes' : null;
