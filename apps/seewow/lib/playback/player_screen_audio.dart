part of 'player_screen.dart';

extension _PlayerAudio on _PlayerScreenState {
  Future<void> _applyAudioPrivacy() async {
    // Queue native player mutations so a late slider update cannot overtake mute.
    _audioWrites = _audioWrites.catchError((Object _) {}).then((_) async {
      if (!mounted) return;
      final gain = _privacy.effectiveVolume;
      try {
        await PlaybackWindow.channel.invokeMethod('audio.volume', {
          'volume': gain / 100,
          'routeToken': _routeToken,
          'sensitive': _privacy.sensitive,
        });
      } catch (_) {}
      if (!mounted) return;
      await _player.setVolume(_privacy.effectiveVolume);
      if (_voice?.active == true) {
        await _voice?.setVolume(_privacy.effectiveVolume);
      }
    });
    if (mounted) _setState(() {});
    await _audioWrites;
  }

  Future<void> _changeVolume(double value) async {
    _privacy.selectVolume(value);
    await _applyAudioPrivacy();
    await _privacy.persist();
    if (_privacy.blocked) _message('本片已标记敏感内容，外放保持静音；请使用已确认的耳机');
  }

  void _toggleMute() {
    if (_muted) {
      _unmute();
    } else {
      _privacy.muted = true;
      _applyAudioPrivacy();
    }
  }

  void _unmute() {
    if (!_muted) return;
    if (!_privacy.unmute()) _message('敏感内容外放保护中，无法解除静音');
    _applyAudioPrivacy();
    _reveal();
  }

  void _voiceChanged() {
    if (!mounted) return;
    final voice = _voice;
    if (voice?.active != true) {
      _level.visible = _foreground && _controls;
      _watchAi.suspend(!_foreground);
      if (voice?.error != null && _voiceErrorShown != voice!.error) {
        _voiceErrorShown = voice.error;
        _message('${voice.error} · 已恢复原片声音');
      }
    }
    _setState(() {});
  }

  /// Opens the commentary panel, creating the controller on first use so a
  /// film that never asks for commentary never builds a second player.
  Future<void> _openCommentary() async {
    if (!mounted) return;
    if (_commentary?.speaking == true) {
      await _commentary!.stop();
      if (mounted) _message('已停止解说，原声音量已恢复');
      return;
    }
    final controller = _commentary ??= await _createCommentary();
    if (controller == null) {
      if (mounted) _message('AI 陪看尚未配置，请先在 AI 设置里填写模型与地址');
      return;
    }
    if (!mounted) return;
    await showCommentaryDialog(
      context,
      controller: controller,
      config: _watchAi.config,
      durationSeconds: _duration > 0 ? _duration : 0,
    );
  }

  Future<CommentaryController?> _createCommentary() async {
    if (!_watchAi.config.enabled || !_watchAi.config.configured) return null;
    final base = await getApplicationSupportDirectory();
    return CommentaryController(
      video: _player,
      source: widget.item,
      client: _watchAi.client,
      synthesizer: SpeechSynthesizer(),
      outputDirectory: Directory('${base.path}/commentary'),
      config: _watchAi.config,
    );
  }

  Future<void> _stopDubbing({bool resumeOriginal = true}) async {
    await _voice?.stop(resumeOriginal: resumeOriginal);
    _watchAi.suspend(!_foreground);
    _level.visible = _foreground && _controls;
    if (mounted) _setState(() {});
  }

  Future<void> _startDubbing() async {
    if (widget.isLive || !widget.item.aiAllowed || !_ready || !_foreground) {
      _message('译配仅用于允许 AI 的前台点播影片');
      return;
    }
    try {
      final config = await VoiceTranslationConfig.load();
      config.validate();
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('开启缓冲语音译配？'),
          content: SingleChildScrollView(
            child: Text(
              '目标语言：${config.language}\n服务：${Uri.parse(config.endpoint).host}\n\n将连续发送每段约 6 秒的原片音频，以 1× 速度生成译音。服务声明保留音色，但可能改变声音细节，缓冲不及时会暂停等候。\n\n不发送播放地址、文件路径或片源凭据。确认你有权使用并向此服务发送音频，且已确认服务的音色使用许可与费用。跳播、后台或小窗会停止译配并恢复原声。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('确认并开启译配'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !_foreground) return;
      final old = _voice;
      if (old != null) {
        old.removeListener(_voiceChanged);
        await old.close();
      }
      final token = await NativeBridge.secretRead(config.secretKey) ?? '';
      if (!mounted || !_foreground) return;
      _ab.clear();
      final voice = DubbingController(
        video: _player,
        source: _target ?? widget.item,
        effectiveVolume: () => _privacy.effectiveVolume,
        client: VoiceTranslationClient(config, token: token),
      );
      _voice = voice;
      _voiceErrorShown = null;
      voice.addListener(_voiceChanged);
      _level.visible = false;
      _watchAi.suspend(true);
      await voice.start();
      if (mounted) _setState(() {});
    } catch (e) {
      _message(
        e is FormatException
            ? '${e.message}；可在播放工具中配置语音服务'
            : '语音译配未能开启，请检查服务配置',
      );
    }
  }

  /// 把音效（EQ）、音调（移调）与画质增强（缩放核 / 抗带 / 锐化）写进
  /// mpv。af 依赖采样率——音频真正出声时才有，所以播放事件里还会补一次。
  /// 增强是加分项：任何一步不可用都静默跳过，绝不打断播放。
  Future<void> _applyEnhancement() async {
    if (!mounted || _player.platform is! NativePlayer) return;
    final native = _player.platform as NativePlayer;
    try {
      final scale = scaleValue(_prefs.scale);
      if (scale != null) {
        await native.setProperty('scale', scale);
      } else if (RenderPerformance.liteVisuals) {
        await native.setProperty('scale', 'bilinear');
      }
      await native.setProperty('deband', debandValue(_prefs.deband) ?? 'no');
      await native.setProperty('vf', sharpenVf(_prefs.sharpen) ?? '');
      int? sampleRate;
      try {
        sampleRate = int.tryParse(
          await native.getProperty('audio-params/samplerate'),
        );
      } catch (_) {}
      await native.setProperty(
        'af',
        buildAf(_prefs.eq, _prefs.semitones, sampleRate),
      );
      _afNeedsApply = sampleRate == null && _prefs.semitones != 0;
    } catch (_) {}
  }

  /// 音效与画质面板：EQ 预设、音调移调、超分增强（缩放核 / 抗带 / 锐化）。
  /// 模型级超分与按内容逐区调色不在本轮（见「诚实边界」），面板里如实说明。
  Future<void> _showEnhancementSheet() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => ListenableBuilder(
      listenable: _prefs,
      builder: (sheetContext, _) {
        final prefs = PlaybackPreferences.I;
        Widget section(String label, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: WowType.monoLabel(
                  8.5,
                  color: WowColors.fade(0.4),
                  spacing: 2,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: children),
            ],
          ),
        );
        Widget chip(
          String label,
          bool selected,
          VoidCallback onTap,
        ) => ActionChip(
          label: Text(label, style: const TextStyle(fontSize: 12)),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: selected
              ? WowColors.accent.withValues(alpha: 0.16)
              : WowColors.fade(0.05),
          side: BorderSide(
            color: selected
                ? WowColors.accent.withValues(alpha: 0.45)
                : WowColors.fade(0.08),
          ),
          onPressed: onTap,
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Container(
              margin: const EdgeInsets.all(14),
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              constraints: const BoxConstraints(maxWidth: 560),
              decoration: BoxDecoration(
                color: WowColors.panel,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: WowColors.line),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '解码、音效与画质',
                        style: WowType.display(18, FontWeight.w600, spacing: -.3),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: WowColors.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _activeDecoder,
                          style: WowType.monoLabel(9, color: WowColors.accent),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  section('解码核心（硬解 / 软解）', [
                    for (final mode in DecoderConfig.availableHwdecModes())
                      chip(
                        mode.shortLabel,
                        prefs.hwdec == mode,
                        () async {
                          await prefs.setDecoder(hwdecMode: mode);
                          await _applyDecoderSettings();
                        },
                      ),
                  ]),
                  section('解码 CPU 核心数', [
                    for (final count in kDecoderThreadOptions)
                      chip(
                        count == 0
                            ? '自动 (${DecoderConfig.resolveThreads(0)}核)'
                            : '$count 核',
                        prefs.decoderThreads == count,
                        () async {
                          await prefs.setDecoder(threads: count);
                          await _applyDecoderSettings();
                        },
                      ),
                  ]),
                  section('音画同步偏移', [
                    SizedBox(
                      width: 460,
                      child: Row(
                        children: [
                          const Icon(Icons.av_timer_rounded, size: 16),
                          Expanded(
                            child: Slider(
                              value: prefs.audioDelayMs
                                  .clamp(-500, 500)
                                  .toDouble(),
                              min: -500,
                              max: 500,
                              divisions: 40,
                              label: '${prefs.audioDelayMs} ms',
                              onChanged: (v) async {
                                await prefs.setDecoder(delayMs: v.round());
                                await _applyDecoderSettings();
                              },
                            ),
                          ),
                          SizedBox(
                            width: 68,
                            child: Text(
                              prefs.audioDelayMs == 0
                                  ? '0 ms'
                                  : '${prefs.audioDelayMs > 0 ? '+' : ''}${prefs.audioDelayMs} ms',
                              style: WowType.monoLabel(10),
                            ),
                          ),
                          IconButton(
                            tooltip: '复位偏移',
                            visualDensity: VisualDensity.compact,
                            onPressed: () async {
                              await prefs.setDecoder(delayMs: 0);
                              await _applyDecoderSettings();
                            },
                            icon: const Icon(Icons.restart_alt, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ]),
                section('音效', [
                  for (final preset in EqPreset.values)
                    chip(
                      preset.label,
                      prefs.eq == preset,
                      () async {
                        await prefs.setEnhancement(eqPreset: preset);
                        await _applyEnhancement();
                      },
                    ),
                ]),
                section('音调', [
                  SizedBox(
                    width: 460,
                    child: Row(
                      children: [
                        const Icon(Icons.music_note_rounded, size: 16),
                        Expanded(
                          child: Slider(
                            value: prefs.semitones.toDouble(),
                            min: -6,
                            max: 6,
                            divisions: 12,
                            label: '${prefs.semitones > 0 ? '+' : ''}'
                                '${prefs.semitones} 半音',
                            onChanged: (v) async {
                              await prefs.setEnhancement(pitch: v.round());
                              await _applyEnhancement();
                            },
                          ),
                        ),
                        SizedBox(
                          width: 62,
                          child: Text(
                            prefs.semitones == 0
                                ? '原调'
                                : '${prefs.semitones > 0 ? '+' : ''}'
                                '${prefs.semitones} 半音',
                            style: WowType.monoLabel(10),
                          ),
                        ),
                        IconButton(
                          tooltip: '复位',
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            await prefs.setEnhancement(pitch: 0);
                            await _applyEnhancement();
                          },
                          icon: const Icon(Icons.restart_alt, size: 18),
                        ),
                      ],
                    ),
                  ),
                ]),
                section('画质增强', [
                  chip(
                    '高细节缩放',
                    prefs.scale == ScaleQuality.high,
                    () async {
                      await prefs.setEnhancement(
                        scaleQuality:
                            prefs.scale == ScaleQuality.high
                                ? ScaleQuality.standard
                                : ScaleQuality.high,
                      );
                      await _applyEnhancement();
                    },
                  ),
                  chip(
                    '抗带状 · ${prefs.deband.label}',
                    prefs.deband == Deband.on,
                    () async {
                      await prefs.setEnhancement(
                        debandLevel:
                            prefs.deband == Deband.on
                                ? Deband.off
                                : Deband.on,
                      );
                      await _applyEnhancement();
                    },
                  ),
                  for (final level in Sharpen.values)
                    chip(
                      level == Sharpen.off ? '锐化关闭' : level.label,
                      prefs.sharpen == level,
                      () async {
                        await prefs.setEnhancement(sharpenLevel: level);
                        await _applyEnhancement();
                      },
                    ),
                ]),
                Text(
                  '锐化与高质量缩放把模糊收边、放大更实；模型级超分'
                  '（Anime4K / FSRCNNX）后续以可下载着色器提供，本轮不冒充。'
                  '按内容（人脸 / 头发 / 天气）逐区调色需要视觉分割模型，'
                  '见「诚实边界」。',
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.6,
                    color: WowColors.muted,
                  ),
                ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

}
