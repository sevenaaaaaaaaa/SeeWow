import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';

import '../features/watch_ai_view.dart';
import '../features/subtitle_dialog.dart';
import '../metadata/subtitles.dart';
import '../watch_ai/watch_ai_controller.dart';
import '../watch_ai/watch_frame.dart';
import '../features/frame_bookmarks_view.dart';
import '../features/playback_settings_view.dart';
import 'playback_preferences.dart';
import 'stream_cache.dart';
import 'cinema_entrance.dart';
import 'playback_window.dart';
import 'local_stream_proxy.dart';
import 'frame_bookmarks.dart';
import 'audio_level.dart';
import 'audio_privacy.dart';
import 'audio_enhancement.dart';
import 'decoder_config.dart';
import '../design/render_performance.dart';
import 'commentary_controller.dart';
import 'playback_gestures.dart';
import 'play_pause_orb.dart';
import 'spectrum_thumb.dart';
import 'speech_synthesizer.dart';
import 'sensitive_content.dart';
import 'voice_translation.dart';
import 'dubbing_controller.dart';
import 'chapters.dart';
import 'chapters_sources.dart';
import 'film_rail.dart';
import 'trickplay.dart';
import 'trickplay_media_kit.dart';
import 'companion_dock.dart';
import 'player_console.dart';
import 'video_look.dart';
import '../features/commentary_view.dart';
import '../features/voice_translation_view.dart';
import '../sources/native_bridge.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../design/desktop_input.dart';
import '../design/liquid_glass.dart';
import '../design/pressable.dart';
import '../design/tokens.dart';
import '../domain/media_item.dart';
import '../remote/remote_hub.dart';

part 'player_screen_platform.dart';
part 'player_screen_audio.dart';
part 'player_screen_content.dart';
part 'player_screen_chrome.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.item,
    this.startAt,
    this.isLive = false,
    this.onProgress,
    this.resolve,
    this.onCompleted,
  });
  final MediaItem item;
  final double? startAt;
  final bool isLive;
  final Future<MediaItem> Function(MediaItem)? resolve;
  final void Function(double position, double duration)? onProgress;

  /// Fired once when the media reaches its end. Used by short-drama mode to
  /// roll into the next episode without a tap. The screen closes itself with
  /// `true` only when it still owns the top route.
  final VoidCallback? onCompleted;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver
    implements RemotePlayback {
  late final WatchAiController _watchAi;
  StreamSubscription<List<String>>? _subtitleSub;
  late final Player _player;
  late final VideoController _controller;
  late final AudioLevel _level;
  final PlaybackWindow _window = PlaybackWindow();
  final AbLoop _ab = AbLoop();
  final _prefs = PlaybackPreferences.I;
  bool _lookTray = false;
  bool _companionOpen = false, _companionCollapsed = false;
  VideoLook get _look => VideoLook.byId(_prefs.look);
  final _privacy = AudioPrivacy(DailyVolumeMemory());
  Timer? _routePoll, _sensitiveTimer;
  String? _routeToken;
  SensitiveContentClient? _sensitiveClient;
  bool _scanningSensitive = false, _locked = false;
  double? _seekPreview;
  bool get _backgroundAllowed => _prefs.background || _locked;
  bool _introDone = false,
      _ready = false,
      _foreground = true,
      _pausedForBackground = false,
      _systemPip = false,
      _enteringPip = false,
      _savingFrame = false,
      _loopSeeking = false;
  double get _volume => _privacy.effectiveVolume;
  DubbingController? _voice;
  CommentaryController? _commentary;
  String? _voiceErrorShown;
  VideoTrack? _backgroundVideoTrack;
  bool get _playbackRunning =>
      _voice?.active == true ? !_voice!.paused : _playing;
  double? get _audioLevelValue =>
      _voice?.active == true ? _voice!.level : _level.level;

  /// 画面亮度 0–1：1 是不压黑，0 压到 80% 黑。Flutter 改不了系统亮度，
  /// 也不想为它引一个插件，所以亮度就是压在画面上的那一层黑。
  double _brightness = 1;
  bool _verticalLeft = false;
  double _verticalBase = 0, _verticalValue = 0;
  bool _verticalHud = false;
  int? _verticalVolumeStep;
  Timer? _verticalHudTimer;
  final _focus = FocusNode();
  final _videoKey = GlobalKey<VideoState>();
  double _lastReported = 0;
  StreamSubscription<bool>? _bufferSub;
  StreamSubscription<String>? _errorSub;
  String? _error;
  MediaItem? _target;
  Timer? _hideTimer;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;
  bool _afNeedsApply = true;
  StreamSubscription<bool>? _completedSub;
  bool _completionFired = false;

  double _position = 0;

  /// 播放位置给界面用的通知器。
  ///
  /// 位置流每秒来很多次，原先每次都 `setState` 重建整棵播放器树——连
  /// `Video` 一起重建，打磨任何一处都要付这个代价。现在只有听这个通知器的
  /// 四处（进度轨、两处时间读数、拖动预览）重建，其余纹丝不动。
  final _positionNotifier = ValueNotifier<double>(0);
  double _duration = 0;
  List<RailMark> _railMarks = const [];
  List<Chapter> _chapters = const [];
  Uint8List? _previewBytes;
  int _previewSeq = 0;
  List<FrameBookmark> _frames = const [];
  bool _playing = false;
  bool _controls = true;
  bool get _muted => _privacy.effectiveVolume == 0;
  bool _buffering = true;
  bool _hoverBar = false;
  bool _mobileFullscreen = false;
  bool _capturingAiFrame = false;
  String _activeDecoder = 'LIBMPV';

  /// 拆到 part 里的扩展方法不能直接调 `setState`（它是 State 的受保护成员，
  /// 在扩展里调会报 invalid_use_of_protected_member）。统一走这个入口。
  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watchAi = WatchAiController(
      title: widget.item.displayTitle,
      contentAllowed: widget.item.aiAllowed,
    )..addListener(_aiChanged);
    unawaited(_loadRailMarks());
    // 首开排队建缩略图条。三条闸：点播、时长已知、本地文件。
    // 远端流每 10 秒一次 seek 会把整部片拖下来，这一刀先不碰。
    if (!widget.isLive &&
        widget.item.duration > 0 &&
        widget.item.kind != MediaKind.audio &&
        _isLocalLocator(widget.item.locator)) {
      unawaited(
        TrickplayQueue.I.start(widget.item, () => MediaKitTrickplaySource()),
      );
    }
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'SeeWow',
        ready: null,
        muted: true,
      ),
    );
    _controller = VideoController(
      _player,
      configuration: DecoderConfig.videoControllerConfig(
        hwdec: _prefs.hwdec,
        gpuRender: _prefs.gpuRender,
      ),
    );
    _level = AudioLevel(_player)..addListener(_aiChanged);
    _window.addListener(_aiChanged);
    // Windows 流畅/集显模式下跳过 2 秒动画片头，防止片头动效与全屏切换叠加导致音画错位。
    _introDone =
        widget.isLive ||
        widget.item.kind == MediaKind.audio ||
        _prefs.entrance == EntranceStyle.none ||
        (Platform.isWindows && RenderPerformance.liteVisuals);
    _prefs.addListener(_playbackPreferencesChanged);
    RemoteHub.instance.attach(this);
    PlaybackWindow.channel.setMethodCallHandler(_platformEvent);
    _subtitleSub = _player.stream.subtitle.listen(
      (lines) => _watchAi.setSubtitle(
        lines.where((s) => s.trim().isNotEmpty).toSet().join('\n'),
      ),
    );
    _posSub = _player.stream.position.listen((p) {
      final seconds = p.inMilliseconds / 1000;
      _watchAi.setPosition(seconds);
      // 不 setState：字段给逻辑用（AB 循环、原生播控），界面走通知器。
      _position = seconds;
      _positionNotifier.value = seconds;
      if (_ab.enabled && _playing && !_loopSeeking && _position >= _ab.b!) {
        _loopSeeking = true;
        _player
            .seek(Duration(milliseconds: (_ab.a! * 1000).round()))
            .whenComplete(() => _loopSeeking = false);
      }
      if ((_position - _lastReported).abs() >= 5 && _duration > 0) {
        _lastReported = _position;
        widget.onProgress?.call(_position, _duration);
        _updateNativePlayback();
      }
    });
    _durSub = _player.stream.duration.listen((d) {
      if (mounted) setState(() => _duration = d.inMilliseconds / 1000);
    });
    _completedSub = _player.stream.completed.listen((done) {
      if (!done || _completionFired) return;
      _completionFired = true;
      final handler = widget.onCompleted;
      if (handler == null) return;
      handler();
      if (!mounted) return;
      // Only close the player when it is still the top route: a settings or
      // subtitle sheet on top must stay put, and the caller reads the null
      // result as "the user did not finish".
      final route = ModalRoute.of(context);
      if (route?.isCurrent == true) Navigator.of(context).maybePop(true);
    });
    _playSub = _player.stream.playing.listen((p) {
      if (mounted) setState(() => _playing = p);
      _updateNativePlayback();
      // 音频参数（采样率）要真正出声才有：第一次出声把移调链补挂上。
      if (p && _afNeedsApply) {
        _afNeedsApply = false;
        _applyEnhancement();
      }
      if (p) unawaited(_refreshActiveDecoder());
    });
    _bufferSub = _player.stream.buffering.listen((b) {
      if (mounted) setState(() => _buffering = b);
    });
    _errorSub = _player.stream.error.listen((e) {
      if (mounted) {
        setState(() {
          _error = '播放失败，请检查片源连接或文件是否可读';
          _buffering = false;
        });
      }
    });
    _open().catchError((Object e) {
      if (mounted) {
        setState(() {
          _error = '无法打开媒体，请检查来源连接后重试';
          _buffering = false;
        });
      }
    });
    _scheduleHide();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      _focus.requestFocus();
      try {
        if (PlaybackWindow.desktop) {
          final wantsFullscreen =
              _prefs.fullscreen &&
              !widget.isLive &&
              widget.item.kind != MediaKind.audio;
          if (wantsFullscreen) {
            // 自动全屏必须等视频输出建好：media_kit 的 TextureHW 在 worker
            // 线程创建 mpv 渲染上下文，主线程同时做全屏过渡（setStyleMask
            // → FlutterView setFrameSize）会让两边竞态，mpv 的配置缓存
            // 断言直接 abort（2026-11-29 崩溃日志）。宽度事件 = 输出就绪。
            if (_player.state.width == null) {
              await _player.stream.width.first.timeout(
                const Duration(seconds: 3),
                onTimeout: () => null,
              );
            }
          }
          // Windows 全屏切换会重建 Win32 HWND / ANGLE 交换链（耗时 150–500ms），
          // 若切换瞬间音轨已在走而视频帧阻塞，音频会永久超前（音画不同步）。
          // 切全屏前短暂暂停，等交换链稳定后再恢复播放即可完全锁住音画同步。
          final pauseForWindowsFullscreen =
              Platform.isWindows && wantsFullscreen && _player.state.playing;
          if (pauseForWindowsFullscreen) await _player.pause();
          await _window.begin(enterFullscreen: wantsFullscreen);
          if (pauseForWindowsFullscreen && mounted) {
            await Future<void>.delayed(const Duration(milliseconds: 140));
            if (mounted && (_foreground || _backgroundAllowed)) {
              await _player.play();
            }
          }
        } else if (_prefs.fullscreen &&
            !widget.isLive &&
            widget.item.kind != MediaKind.audio) {
          if (_player.state.width == null) {
            await _player.stream.width.first.timeout(
              const Duration(seconds: 3),
              onTimeout: () => null,
            );
          }
          await _toggleFullscreen();
        }
        await _configureBackground();
      } catch (_) {
        if (mounted) _message('系统窗口或后台能力暂不可用，仍可在当前窗口播放');
      }
    });
  }

  void _aiChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasRunning = _playbackRunning;
    _foreground = state == AppLifecycleState.resumed;
    _level.visible = _foreground && _controls && _voice?.active != true;
    if (state == AppLifecycleState.resumed) {
      if (_backgroundVideoTrack != null) {
        final track = _backgroundVideoTrack!;
        _backgroundVideoTrack = null;
        _player.setVideoTrack(track);
      }
      _watchAi.suspend(false);
      if (_pausedForBackground) {
        _pausedForBackground = false;
        _player.play();
      }
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _watchAi.suspend(true);
      if (Platform.isIOS &&
          _backgroundAllowed &&
          !_systemPip &&
          !_enteringPip &&
          widget.item.kind != MediaKind.audio) {
        _backgroundVideoTrack ??= _player.state.track.video;
        _player.setVideoTrack(VideoTrack.no());
      }
      if (_voice?.active == true) {
        _stopDubbing(resumeOriginal: _backgroundAllowed || _systemPip);
      }
      if (!_backgroundAllowed && !_systemPip && !_enteringPip) {
        _pausedForBackground = wasRunning;
        _player.pause();
      }
    }
  }

  void _message(String text, {SnackBarAction? action}) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text), action: action));
    }
  }

  void _playbackPreferencesChanged() {
    _scanUnavailable = false;
    _configureSensitiveScan();
    final allowMeter = _allowAudioMeter(_target?.locator ?? widget.item.locator);
    _level.enable(allowMeter);
    unawaited(_applyDecoderSettings());
    _configureBackground().catchError((Object _) {
      _message('后台播放设置未能应用，请检查系统支持');
    });
    if (mounted) setState(() {});
  }

  /// 音频电平采样会每 4 秒另起一个 libmpv 解码实例并写临时 WAV。
  /// 网络流（重拉分片翻倍占带宽）与 Windows 集显/流畅模式默认关闭，避免抢占
  /// 低压 CPU 与磁盘 I/O 引起全屏卡顿和音画漂移。
  bool _allowAudioMeter(String locator) {
    if (!_prefs.meter) return false;
    if (StreamCache.isNetwork(locator)) return false;
    if (Platform.isWindows && RenderPerformance.liteVisuals) return false;
    return true;
  }

  Future<void> _applyDecoderSettings() async {
    if (!mounted || _player.platform is! NativePlayer) return;
    final native = _player.platform as NativePlayer;
    final props = DecoderConfig.mpvProperties(
      hwdec: _prefs.hwdec,
      threads: _prefs.decoderThreads,
      performance: _prefs.performance,
      audioDelayMs: _prefs.audioDelayMs,
      highScale: _prefs.scale == ScaleQuality.high,
    );
    for (final entry in props.entries) {
      try {
        await native.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
    await _refreshActiveDecoder();
  }

  Future<void> _refreshActiveDecoder() async {
    if (!mounted || _player.platform is! NativePlayer) return;
    final native = _player.platform as NativePlayer;
    try {
      final current = await native.getProperty('hwdec-current');
      final threads = DecoderConfig.resolveThreads(_prefs.decoderThreads);
      final label = DecoderConfig.formatActiveDecoder(current, threads);
      if (mounted && label != _activeDecoder) {
        setState(() => _activeDecoder = label);
      }
    } catch (_) {}
  }

  void _finishEntrance() {
    if (!mounted || _introDone) return;
    setState(() => _introDone = true);
    if (_ready && (_foreground || _backgroundAllowed)) _player.play();
  }

  Future<void> _audioWrites = Future.value();

  bool _scanUnavailable = false;
  Future<void> _seekTo(double seconds) async {
    if (widget.isLive) return;
    final resume = _voice?.active == true && _voice?.paused == false;
    if (_voice?.active == true) await _stopDubbing(resumeOriginal: false);
    _ab.clear();
    await _player.seek(
      Duration(milliseconds: (seconds.clamp(0, _duration) * 1000).round()),
    );
    if (resume) await _player.play();
    if (mounted) _reveal();
  }

  Future<void> _open() async {
    final target = await widget.resolve?.call(widget.item) ?? widget.item;
    if (!mounted) return;
    _target = target;
    _level.source = target;
    await _privacy.load();
    if (!mounted) return;
    if (hasSensitiveMetadata(target.metadata) ||
        hasSensitiveMetadata(widget.item.metadata)) {
      _privacy.detectSensitive();
    }
    await _readAudioRoute();
    if (!mounted) return;
    _routePoll = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _readAudioRoute(),
    );
    await _applyAudioPrivacy();
    // PlayerConfiguration.muted closes the startup window; gain zero now keeps
    // silence even when the dubbing engine releases its own native mute flag.
    if (_player.platform is NativePlayer) {
      final native = _player.platform as NativePlayer;
      await native.setProperty('mute', 'no');
      // 开片前写入解码核心、线程上限与音画同步参数，避免默认 hwdec=auto 在
      // Windows Intel 核显上卡死或全屏音画漂移。
      await _applyDecoderSettings();
      // 在线播放：分片落盘 + 30 秒前向缓冲。本地文件与直播也走同一条路径，
      // 但只有 http(s) 才打开磁盘缓存，免得本地播放也去写一份副本。
      await StreamCache.apply(
        network: StreamCache.isNetwork(target.locator),
        set: native.setProperty,
      );
    }
    if (!mounted) return;
    await _player.open(
      Media(
        target.locator,
        httpHeaders: target.httpHeaders.isEmpty ? null : target.httpHeaders,
      ),
      play: false,
    );
    if (widget.isLive) {
      await _applyAudioPrivacy();
      _ready = true;
      _configureSensitiveScan();
      await _player.play();
      return;
    }
    final start = widget.startAt ?? widget.item.position;
    if (start > 5) {
      await _player.seek(Duration(milliseconds: (start * 1000).round()));
    }
    await _applyAudioPrivacy();
    _ready = true;
    _configureSensitiveScan();
    unawaited(_loadChapters());
    await _applyEnhancement();
    await _level.enable(_allowAudioMeter(target.locator));
    if (_introDone && (_foreground || _backgroundAllowed)) await _player.play();
    unawaited(_refreshActiveDecoder());
  }

  void _scheduleHide() {
    if (Platform.environment['SEEWOW_KEEP_CONTROLS'] == '1') return;
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_hoverBar && _introDone && _playbackRunning) {
        setState(() => _controls = false);
        _level.visible = false;
      }
    });
  }

  void _reveal() {
    if (_locked || !mounted) return;
    setState(() => _controls = true);
    _level.visible = _foreground && _voice?.active != true;
    _scheduleHide();
  }

  /// 竖向滑动起手：记住起点值，之后只加比例，手抖不会累积漂移。
  void _verticalBegin(bool left) {
    _verticalLeft = left;
    _verticalBase = left ? _brightness : _volume / 100;
    _verticalVolumeStep = null;
    _verticalHudTimer?.cancel();
    setState(() {
      _verticalValue = _verticalBase;
      _verticalHud = true;
    });
  }

  void _verticalMove(bool left, double fraction) {
    final v = PlaybackGestures.verticalValue(_verticalBase, fraction);
    if (left) {
      setState(() => _brightness = v);
    } else if (!_privacy.blocked) {
      // 走 _changeVolume 而不是直给播放器：敏感内容与耳机规则都在那里。
      // 只在整百分点变了才提交：每个 move 事件都写一次盘会把拖动拖成卡顿。
      final step = (v * 100).round();
      if (step != _verticalVolumeStep) {
        _verticalVolumeStep = step;
        _changeVolume(step.toDouble());
      }
    }
    if (mounted) setState(() => _verticalValue = v);
  }

  void _verticalEnd() {
    _verticalHudTimer?.cancel();
    _verticalHudTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _verticalHud = false);
    });
  }

  void _togglePlay() {
    if (_systemPip && Platform.isIOS) {
      PlaybackWindow.channel.invokeMethod('pip.stop');
      return;
    }
    if (!_introDone) {
      _finishEntrance();
      return;
    }
    if (_voice?.active == true) {
      _voice!.togglePause();
    } else {
      _player.playOrPause();
    }
    _reveal();
  }

  void _seekBy(double seconds) {
    if (widget.isLive) return;
    final target = (_position + seconds).clamp(0, _duration);
    _seekTo(target.toDouble());
    _reveal();
  }

  // Remote playback surface used by the LAN remote server.
  @override
  String get remoteTitle => widget.item.displayTitle;
  @override
  Duration get remotePosition =>
      Duration(milliseconds: (_position * 1000).round());
  @override
  Duration get remoteDuration =>
      Duration(milliseconds: (_duration * 1000).round());
  @override
  bool get remotePlaying => _playing;
  @override
  double get remoteVolume => _volume;
  @override
  Future<void> remoteToggle() async {
    if (_playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
  }

  @override
  Future<void> remoteSeek(Duration position) async {
    if (widget.isLive) return;
    final total = remoteDuration;
    var target = position;
    if (target < Duration.zero) target = Duration.zero;
    if (total > Duration.zero && target > total) target = total;
    await _player.seek(target);
  }

  @override
  Future<void> remoteSetVolume(double volume) => _changeVolume(volume);

  @override
  void dispose() {
    RemoteHub.instance.detach(this);
    if (_mobileFullscreen) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        ),
      );
      unawaited(SystemChrome.setPreferredOrientations([]));
    }
    WidgetsBinding.instance.removeObserver(this);
    _prefs.removeListener(_playbackPreferencesChanged);
    _level.dispose();
    _window.removeListener(_aiChanged);
    _voice?.removeListener(_voiceChanged);
    _voice?.close();
    _routePoll?.cancel();
    _sensitiveTimer?.cancel();
    _sensitiveClient?.close();
    PlaybackWindow.channel.setMethodCallHandler(null);
    _window.close().catchError((Object _) {});
    if (Platform.isIOS || Platform.isAndroid) {
      PlaybackWindow.channel.invokeMethod('end').catchError((Object _) => null);
    }
    _subtitleSub?.cancel();
    _watchAi.dispose();
    _hideTimer?.cancel();
    _commentary?.close();
    _completedSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _bufferSub?.cancel();
    _errorSub?.cancel();
    if (_duration > 0) widget.onProgress?.call(_position, _duration);
    _player.dispose();
    _positionNotifier.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _locked) _message('触控已锁定，请先长按解锁');
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            // 焦点在输入框里（小映的提问框、字幕搜索…）时不抢键：s 存帧、
            // m 静音、b 设 AB 点、l 锁屏这些单键在打字时命中就是错。
            if (textInputHasFocus()) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.keyL ||
                (_locked && event.logicalKey == LogicalKeyboardKey.escape)) {
              _toggleScreenLock();
              return KeyEventResult.handled;
            }
            if (_locked) return KeyEventResult.handled;
            switch (event.logicalKey) {
              case LogicalKeyboardKey.space:
                _togglePlay();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowLeft:
                _seekBy(-10);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowRight:
                _seekBy(30);
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowUp:
                _changeVolume(_volume + 5);
                _reveal();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.arrowDown:
                _changeVolume(_volume - 5);
                _reveal();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.keyM:
                _toggleMute();
                _reveal();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.keyF:
                _toggleFullscreen();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.escape:
                if (_window.mini) {
                  _miniPlayer();
                } else if (_window.fullscreen || _mobileFullscreen) {
                  _toggleFullscreen();
                } else {
                  Navigator.of(context).maybePop();
                }
                return KeyEventResult.handled;
              case LogicalKeyboardKey.keyB:
                _markLoop();
                return KeyEventResult.handled;
              case LogicalKeyboardKey.keyS:
                _saveFrame();
                return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: MouseRegion(
            cursor: _controls
                ? SystemMouseCursors.basic
                : SystemMouseCursors.none,
            onHover: (_) {
              if (!_controls && !_locked) _reveal();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                PlaybackGestures(
                  locked: _locked,
                  // 位置走通知器：按下时才读当前值，位置跳动不会重建这一层，
                  // 也就不会连带重建下面那个 Video。
                  positionListenable: _positionNotifier,
                  position: _position,
                  duration: _duration,
                  seekEnabled: !widget.isLive && _introDone && _ready,
                  onSeek: _seekTo,
                  onPreview: (v) {
                    if (mounted) setState(() => _seekPreview = v);
                  },
                  onToggleLock: _toggleScreenLock,
                  onUnmute: _unmute,
                  // 桌面：双击全屏、滚轮调音量（触屏不产生滚轮）。
                  onDoubleTap: () => _toggleFullscreen(),
                  onWheel: (dy) {
                    _changeVolume(_volume + (dy < 0 ? 5 : -5));
                    _reveal();
                  },
                  onVerticalBegin: _verticalBegin,
                  onVerticalUpdate: _verticalMove,
                  onVerticalEnd: _verticalEnd,
                  onTap: () {
                    if (_locked) return;
                    if (_controls) {
                      setState(() => _controls = false);
                      _hideTimer?.cancel();
                    } else {
                      _reveal();
                    }
                  },
                  // The look wraps the picture, not the chrome: the console
                  // must stay legible whatever grade is on the screen.
                  child: VideoLookView(
                    look: _look,
                    enabled:
                        !widget.isLive || _prefs.look != VideoLook.native.id,
                    child: Video(
                      key: _videoKey,
                      controller: _controller,
                      controls: NoVideoControls,
                      pauseUponEnteringBackgroundMode: false,
                      resumeUponEnteringForegroundMode: false,
                      subtitleViewConfiguration: SubtitleViewConfiguration(
                        visible:
                            !(_watchAi.active &&
                                _watchAi.config.subtitles &&
                                _watchAi.currentText.isNotEmpty),
                      ),
                      fill: Colors.black,
                    ),
                  ),
                ),
                if (_brightness < 1)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(
                          alpha: (1 - _brightness) * .8,
                        ),
                      ),
                    ),
                  ),
                if (widget.item.kind == MediaKind.audio)
                  IgnorePointer(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.album_outlined,
                              size: 100,
                              color: Color(0xFFD4EF88),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              widget.item.title,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              '${widget.item.artist} · ${widget.item.album}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 14,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_error != null)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      color: Colors.black87,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            color: Colors.white,
                            size: 32,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: const TextStyle(color: Colors.white),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            child: const Text('返回片库'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if ((_buffering || _voice?.preparing == true) && _error == null)
                  const Center(child: _Ring()),
                if (_voice?.active == true && !_systemPip)
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: _controls ? 170 : 32,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          color: Colors.black87,
                          child: Text(
                            _voice!.preparing
                                ? '语音译配缓冲中 · 等待服务'
                                : _voice!.text.isEmpty
                                ? '译配中 · 服务声明保留音色'
                                : _voice!.text,
                            textAlign: TextAlign.center,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xffffe3ad),
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_watchAi.active &&
                    _watchAi.config.subtitles &&
                    _watchAi.currentText.isNotEmpty)
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom:
                        (_controls ? 168 : 36) +
                        MediaQuery.paddingOf(context).bottom,
                    child: IgnorePointer(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 900),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .72),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _watchAi.currentText,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                    ),
                                  ),
                                  if (_watchAi.translation != null) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      _watchAi.translation!,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Color(0xFFFFE3AD),
                                        fontSize: 16,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_systemPip && Platform.isIOS && _foreground)
                  Center(
                    child: FilledButton(
                      onPressed: () =>
                          PlaybackWindow.channel.invokeMethod('pip.stop'),
                      child: const Text('恢复到应用内播放'),
                    ),
                  ),
                if (!_systemPip && !_locked)
                  AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: const Duration(milliseconds: 240),
                    curve: WowMotion.page,
                    child: IgnorePointer(
                      ignoring: !_controls,
                      child: _controlsLayer(),
                    ),
                  ),
                if (_companionOpen)
                  CompanionDock(
                    collapsed: _companionCollapsed,
                    busy: _watchAi.busy,
                    onCollapse: () =>
                        setState(() => _companionCollapsed = true),
                    onExpand: () => setState(() => _companionCollapsed = false),
                    panel: WatchCompanionPanel(
                      controller: _watchAi,
                      capture: _captureAiFrame,
                      onImportSubtitle: _importSubtitle,
                      onSelectSubtitle: _selectSubtitle,
                      onCollapse: () =>
                          setState(() => _companionCollapsed = true),
                      onClose: _closeCompanion,
                    ),
                  ),
                if (_seekPreview != null)
                  Center(
                    child: IgnorePointer(
                      child: ValueListenableBuilder<double>(
                        valueListenable: _positionNotifier,
                        builder: (context, position, _) => _gestureBadge(
                          '${playbackTime(_seekPreview!)}  /  ${playbackTime(_duration)}\n'
                          '${_seekPreview! >= position ? '+' : ''}${(_seekPreview! - position).round()} 秒 · 松手跳转',
                        ),
                      ),
                    ),
                  ),
                if (_verticalHud)
                  Positioned(
                    top: 48 + MediaQuery.paddingOf(context).top,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: _gestureBadge(
                          '${_verticalLeft ? '亮度' : '音量'} '
                          '${(_verticalValue * 100).round()}%',
                        ),
                      ),
                    ),
                  ),
                if (_locked)
                  Positioned(
                    right: 20,
                    top: 24 + MediaQuery.paddingOf(context).top,
                    child: Semantics(
                      label: '触控已锁定，长按解锁',
                      button: true,
                      child: Tooltip(
                        message: '双指长按画面或长按此处解锁 · L / Esc',
                        child: GestureDetector(
                          onLongPress: _toggleScreenLock,
                          child: _gestureBadge('🔒  长按解锁'),
                        ),
                      ),
                    ),
                  ),
                if (!_introDone && _error == null)
                  CinemaEntrance(
                    style: _prefs.entrance,
                    title: widget.item.displayTitle,
                    onComplete: _finishEntrance,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 本地文件才建 trickplay：http(s) 流走 Range 请求，代价不可控。
  static bool _isLocalLocator(String locator) {
    final uri = Uri.tryParse(locator);
    return uri == null || !(uri.scheme == 'http' || uri.scheme == 'https');
  }

}
