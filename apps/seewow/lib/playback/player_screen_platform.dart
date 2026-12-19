part of 'player_screen.dart';

extension _PlayerPlatform on _PlayerScreenState {
  Future<void> _configureBackground() async {
    if (!(Platform.isIOS || Platform.isAndroid)) return;
    await PlaybackWindow.channel.invokeMethod('background', {
      'enabled': _backgroundAllowed,
      'title': widget.item.displayTitle,
    });
    _updateNativePlayback();
  }

  void _updateNativePlayback() {
    if (!(Platform.isIOS || Platform.isAndroid)) return;
    PlaybackWindow.channel
        .invokeMethod('update', {
          'title': widget.item.displayTitle,
          'playing': _playing,
          'position': (_position * 1000).round(),
          'duration': (_duration * 1000).round(),
        })
        .catchError((Object _) => null);
  }

  Future<void> _platformEvent(MethodCall call) async {
    if (!mounted) return;
    final args = call.arguments is Map ? call.arguments as Map : const {};
    if (call.method == 'audio.routeChanged') {
      _acceptAudioRoute(args);
      return;
    }
    if (call.method == 'pip.mode') {
      final active = args['active'] == true;
      if (!active) LocalStreamProxy.instance.clear();
      _setState(() => _systemPip = active);
    }
    if (call.method == 'pip.restore') {
      _setState(() => _systemPip = false);
      if (args['position'] is num) {
        await _player.seek(
          Duration(milliseconds: (args['position'] as num).round()),
        );
      }
      if (args['playing'] == true && (_foreground || _backgroundAllowed)) {
        await _player.play();
      }
    }
    if (call.method == 'action') {
      switch (args['action']) {
        case 'play':
          if (_voice?.active == true) {
            if (_voice!.paused) await _voice!.togglePause();
          } else {
            await _player.play();
          }
        case 'pause':
          if (_voice?.active == true) {
            if (!_voice!.paused) await _voice!.togglePause();
          } else {
            await _player.pause();
          }
        case 'toggle':
          _togglePlay();
        case 'stop':
          if (_locked) {
            _toggleScreenLock();
            await WidgetsBinding.instance.endOfFrame;
          }
          if (mounted) Navigator.of(context).maybePop();
        case 'seek':
          if (args['position'] is num) {
            await _seekTo((args['position'] as num).toDouble() / 1000);
          }
      }
    }
  }

  Future<void> _miniPlayer() async {
    try {
      if (_voice?.active == true) await _stopDubbing();
      if (PlaybackWindow.desktop) {
        await _window.toggleMini();
        if (mounted) _setState(() {});
      } else {
        _enteringPip = true;
        final target = _target ?? widget.item;
        final resume = _player.state.playing;
        if (Platform.isIOS) await _player.pause();
        var pipUrl = target.locator;
        var pipHeaders = target.httpHeaders;
        if (Platform.isIOS && pipHeaders.isNotEmpty) {
          try {
            pipUrl = await LocalStreamProxy.instance.urlFor(
              Uri.parse(target.locator),
              Map.of(pipHeaders),
            );
            pipHeaders = const {};
          } catch (_) {
            // Fall back and let the native side explain the limitation.
          }
        }
        try {
          final ok = await PlaybackWindow.channel.invokeMethod<bool>('pip', {
            'url': pipUrl,
            'headers': pipHeaders,
            'position': (_position * 1000).round(),
            'playing': resume,
            'volume': _privacy.effectiveVolume / 100,
            'routeToken': _routeToken,
            'sensitive': _privacy.sensitive,
          });
          if (ok != true) throw const FormatException('此设备或当前媒体格式不支持系统画中画');
          if (mounted) _setState(() => _systemPip = true);
        } catch (_) {
          if (resume && Platform.isIOS) await _player.play();
          rethrow;
        } finally {
          _enteringPip = false;
        }
      }
    } catch (e) {
      _message(
        e is PlatformException
            ? (e.message ?? '系统小窗不可用')
            : e is FormatException
            ? e.message
            : '系统小窗不可用',
      );
    }
    if (mounted) _reveal();
  }

  Future<void> _readAudioRoute({bool event = false}) async {
    try {
      final result = await PlaybackWindow.channel
          .invokeMapMethod<String, dynamic>('audio.route');
      if (!mounted || result == null) return;
      _acceptAudioRoute(result, event: event);
    } catch (_) {
      /* Unavailable platforms retain the conservative unknown route. */
    }
  }

  void _acceptAudioRoute(Map args, {bool event = true}) {
    final token = '${args['token'] ?? args['route']}';
    if (!event && token == _routeToken) return;
    _routeToken = token;
    _privacy.changeRoute(switch (args['route']) {
      'headphones' => AudioOutputRoute.headphones,
      'speaker' => AudioOutputRoute.speaker,
      _ => AudioOutputRoute.unknown,
    });
    _applyAudioPrivacy();
    if (event) _message('音频输出已变化，已静音；双击画面按新输出音量恢复');
  }

  void _detectSensitive() {
    if (_privacy.sensitive) return;
    _privacy.detectSensitive();
    _sensitiveTimer?.cancel();
    _applyAudioPrivacy();
    _message(_privacy.blocked ? '本片已识别或标记为敏感内容，外放保持静音' : '本片已标记敏感内容，切换外放时保持静音');
  }

  void _configureSensitiveScan() {
    _sensitiveTimer?.cancel();
    _sensitiveClient?.close();
    _sensitiveClient = null;
    if (_privacy.sensitive ||
        !widget.item.aiAllowed ||
        !(_target ?? widget.item).aiAllowed ||
        widget.item.kind == MediaKind.audio ||
        !_prefs.sensitiveScan ||
        _prefs.sensitiveEndpoint.isEmpty) {
      return;
    }
    _sensitiveClient = SensitiveContentClient(_prefs.sensitiveEndpoint);
    _sensitiveTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _scanSensitive(),
    );
  }

  Future<void> _scanSensitive() async {
    final client = _sensitiveClient;
    if (client == null ||
        _scanningSensitive ||
        _privacy.sensitive ||
        !_ready ||
        !_foreground ||
        !_playing ||
        _systemPip ||
        !_introDone ||
        _capturingAiFrame) {
      return;
    }
    _scanningSensitive = true;
    try {
      final bytes = await reduceWatchFrame(
        await _player.screenshot(format: 'image/jpeg'),
      );
      if (bytes != null &&
          await client.detect(bytes) &&
          mounted &&
          identical(client, _sensitiveClient)) {
        _detectSensitive();
      }
    } catch (_) {
      if (mounted && identical(client, _sensitiveClient)) {
        _sensitiveTimer?.cancel();
        _setState(() => _scanUnavailable = true);
        _message('本机敏感画面检测不可用，仍按内容标记保护；可在播放设置重试');
      }
    } finally {
      _scanningSensitive = false;
    }
  }

  void _toggleScreenLock() {
    _setState(() {
      _locked = !_locked;
      _controls = !_locked;
      _seekPreview = null;
    });
    _hideTimer?.cancel();
    _level.visible = !_locked && _foreground && _voice?.active != true;
    _configureBackground().catchError((Object _) {
      _message('系统未允许后台播放，请保持应用在前台');
    });
    if (!_locked) _reveal();
    _message(_locked ? '触控已锁定，继续播放；双指长按或长按锁按钮解锁' : '触控已解锁');
  }

  Future<void> _toggleFullscreen() async {
    if (PlaybackWindow.desktop) {
      try {
        final resumeOnWindows = Platform.isWindows && _player.state.playing;
        if (resumeOnWindows) await _player.pause();
        await _window.toggleFullscreen();
        if (resumeOnWindows && mounted) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          if (mounted && (_foreground || _backgroundAllowed)) {
            await _player.play();
          }
        }
        if (mounted) _setState(() {});
      } catch (_) {
        _message('系统全屏暂不可用');
      }
      return;
    }
    // Keep our controls on the current route when rotating the mobile player.
    _setState(() => _mobileFullscreen = !_mobileFullscreen);
    await SystemChrome.setEnabledSystemUIMode(
      _mobileFullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.manual,
      overlays: _mobileFullscreen ? [] : SystemUiOverlay.values,
    );
    await SystemChrome.setPreferredOrientations(
      _mobileFullscreen
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [],
    );
    if (mounted) _reveal();
  }

}
