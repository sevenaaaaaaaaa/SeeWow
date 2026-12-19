import '../playback/decoder_config.dart';
import '../playback/playback_preferences.dart';

/// 全局 UI 渲染性能闸门：各视觉组件统一读取这里，避免在每个页面各自判断平台。
class RenderPerformance {
  const RenderPerformance._();

  /// 当前是否应使用轻量流畅视觉（Windows 默认开启，可在设置里切换）。
  static bool get liteVisuals =>
      DecoderConfig.useLiteVisuals(PlaybackPreferences.I.performance);
}
