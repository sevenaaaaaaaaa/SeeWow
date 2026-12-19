part of 'player_screen.dart';

extension _PlayerChrome on _PlayerScreenState {
  Widget _gestureBadge(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.white24),
    ),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white, fontSize: 14),
    ),
  );

  Widget _controlsLayer() {
    if (_window.mini) {
      return Stack(
        children: [
          Positioned(
            left: 4,
            right: 4,
            bottom: 4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .75),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _togglePlay,
                    tooltip: '播放／暂停',
                    icon: Icon(
                      _playbackRunning ? Icons.pause : Icons.play_arrow,
                      color: Colors.white,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      widget.item.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                  IconButton(
                    onPressed: _miniPlayer,
                    tooltip: '恢复播放器',
                    icon: const Icon(Icons.open_in_full, color: Colors.white),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: '停止并关闭',
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xB3000000),
                  Colors.transparent,
                  Colors.transparent,
                  Color(0xCC000000),
                ],
                stops: [0, 0.22, 0.62, 1],
              ),
            ),
          ),
        ),
        Positioned(
          left: 16 + MediaQuery.paddingOf(context).left,
          top: 12 + MediaQuery.paddingOf(context).top,
          right: 16 + MediaQuery.paddingOf(context).right,
          child: _topBar(),
        ),
        // 播放／暂停长在画面上：不必先调出控件条，再去底边找那个小图标。
        // 控件条里那一个保留，给习惯底边的人；两处调的是同一个 _togglePlay。
        Center(
          child: PlayPauseOrb(
            playing: _playbackRunning,
            onPressed: _togglePlay,
          ),
        ),
        Positioned(
          left: 12 + MediaQuery.paddingOf(context).left,
          right: 12 + MediaQuery.paddingOf(context).right,
          bottom: 12 + MediaQuery.paddingOf(context).bottom,
          child: _controlBar(),
        ),
      ],
    );
  }

  Widget _topBar() {
    return Row(
      children: [
        Pressable(
          onTap: () => Navigator.of(context).maybePop(),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.35),
            ),
            child: const Icon(
              Icons.close_rounded,
              size: 17,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: WowType.display(
                  19,
                  FontWeight.w500,
                  spacing: -0.5,
                  height: 1.0,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_privacy.routeLabel} · ${_privacy.blocked
                    ? '敏感内容外放静音'
                    : _muted
                    ? '已静音 · 双击画面恢复'
                    : '${_volume.round()}%'}'
                ' · ${_privacy.sensitive
                    ? '本片敏感标记'
                    : _sensitiveClient == null
                    ? '仅检查内容标记'
                    : _scanUnavailable
                    ? '画面检测不可用'
                    : '本机抽帧检测'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: WowType.monoLabel(
                  8.5,
                  color: Colors.white.withValues(alpha: 0.55),
                  spacing: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          tooltip: '播放工具',
          icon: const Icon(Icons.more_horiz, color: Colors.white),
          onSelected: (value) async {
            _hideTimer?.cancel();
            switch (value) {
              case 'lock':
                _toggleScreenLock();
              case 'sensitive':
                _detectSensitive();
              case 'frame':
                await _saveFrame();
              case 'frames':
                await _showFrames();
              case 'ab':
                await _markLoop();
              case 'clear':
                _setState(() => _ab.clear());
                _message('AB 循环已停止');
              case 'mini':
                await _miniPlayer();
              case 'preferences':
                await configurePlayback(context);
              case 'voice-config':
                await configureVoiceTranslation(context);
              case 'voice':
                await _startDubbing();
              case 'voice-stop':
                await _stopDubbing();
              case 'commentary':
                await _openCommentary();
            }
            if (mounted) _reveal();
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'lock', child: Text('锁定触控，继续播放 · L')),
            PopupMenuItem(
              value: 'sensitive',
              enabled: !_privacy.sensitive,
              child: Text(_privacy.sensitive ? '本片敏感内容保护已启用' : '将本片标记为敏感内容'),
            ),
            if (widget.item.kind != MediaKind.audio)
              const PopupMenuItem(value: 'frame', child: Text('收藏当前精彩帧 · S')),
            const PopupMenuItem(value: 'frames', child: Text('本片精彩帧收藏')),
            if (!widget.isLive)
              PopupMenuItem(
                value: 'ab',
                child: Text(
                  _ab.a == null || _ab.enabled ? '标记 A 点 · B' : '标记 B 点并循环 · B',
                ),
              ),
            if (_ab.a != null)
              const PopupMenuItem(value: 'clear', child: Text('清除 AB 循环')),
            if (widget.item.kind != MediaKind.audio)
              PopupMenuItem(
                value: 'mini',
                child: Text(PlaybackWindow.desktop ? '置顶小窗' : '系统画中画'),
              ),
            const PopupMenuItem(value: 'preferences', child: Text('放映与后台播放设置')),
            if (!widget.isLive &&
                widget.item.kind != MediaKind.audio &&
                widget.item.aiAllowed)
              PopupMenuItem(
                value: _voice?.active == true ? 'voice-stop' : 'voice',
                child: Text(
                  _voice?.active == true ? '停止译配，恢复原声' : '开启语音译配 · 实验性',
                ),
              ),
            if (widget.item.aiAllowed)
              const PopupMenuItem(
                value: 'voice-config',
                child: Text('配置语音译配 API'),
              ),
            if (widget.item.aiAllowed && !widget.isLive)
              PopupMenuItem(
                value: 'commentary',
                child: Text(
                  _commentary?.speaking == true ? '停止自动解说' : '自动解说 · 生成并朗读',
                ),
              ),
          ],
        ),
        if (widget.item.kind != MediaKind.audio)
          PopupMenuButton<String>(
            tooltip: '字幕与轨道',
            icon: const Icon(Icons.subtitles_outlined, color: Colors.white),
            onSelected: (value) async {
              _hideTimer?.cancel();
              switch (value) {
                case 'tracks':
                  await _selectSubtitle();
                case 'import':
                  await _importSubtitle();
                case 'nearby':
                  await _nearbySubtitles();
                case 'online':
                  await _findSubtitle();
              }
              if (mounted) _reveal();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'tracks', child: Text('内嵌与已加载字幕轨道')),
              PopupMenuItem(value: 'nearby', child: Text('缓存与同目录字幕')),
              PopupMenuItem(value: 'import', child: Text('导入本地字幕文件')),
              PopupMenuItem(value: 'online', child: Text('搜索在线字幕')),
            ],
          ),
        if (widget.item.kind != MediaKind.audio && widget.item.aiAllowed)
          IconButton(
            tooltip: 'AI 字幕与小映陪看',
            onPressed: _toggleCompanion,
            icon: Icon(
              Icons.face_3_outlined,
              color: _companionOpen || _watchAi.config.enabled
                  ? const Color(0xFFFFE3AD)
                  : Colors.white,
              size: 24,
            ),
          ),
        if (widget.isLive) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: const Color(0xFFD5372F),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  'LIVE',
                  style: WowType.monoLabel(
                    8,
                    color: Colors.white,
                    spacing: 1.6,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (MediaQuery.sizeOf(context).width >= 600)
          Tooltip(
            message: '点击切换解码核心、线程数与音画同步',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: _showEnhancementSheet,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                  color: Colors.white.withValues(alpha: 0.06),
                ),
                child: Text(
                  _activeDecoder,
                  style: WowType.monoLabel(
                    8,
                    color: Colors.white.withValues(alpha: 0.82),
                    spacing: 1.4,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _controlBar() {
    final compact = MediaQuery.sizeOf(context).width < 600;
    final look = _look;
    return MouseRegion(
      onEnter: (_) {
        _hoverBar = true;
        _hideTimer?.cancel();
      },
      onExit: (_) {
        _hoverBar = false;
        _scheduleHide();
      },
      child: LiquidGlass(
        radius: 20,
        tint: const Color(0xFF0B0D12),
        opacity: RenderPerformance.liteVisuals ? .90 : .82,
        blur: RenderPerformance.liteVisuals ? 0 : null,
        edge: .26,
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (_prefs.meter) ...[
                  Tooltip(
                    message: _voice?.active == true
                        ? '译音 PCM 音频电平驱动的频谱'
                        : '原片 PCM 采样的 RMS 电平驱动的频谱',
                    child: SizedBox(
                      width: compact ? 56 : 86,
                      child: SpectrumMeter(
                        level: _audioLevelValue,
                        height: 16,
                        bars: compact ? 10 : 16,
                        active: _playbackRunning,
                        semanticLabel: _audioLevelValue == null
                            ? '音量频谱，暂无电平'
                            : '音量频谱 ${((_audioLevelValue ?? 0) * 100).round()}%',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (widget.isLive) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFFD5372F),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'LIVE',
                    style: WowType.monoLabel(
                      9.5,
                      color: Colors.white.withValues(alpha: 0.85),
                      spacing: 1.6,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '直播中',
                    style: WowType.monoLabel(
                      9.5,
                      color: Colors.white.withValues(alpha: 0.38),
                      spacing: 0.8,
                    ),
                  ),
                ] else
                  ValueListenableBuilder<double>(
                    valueListenable: _positionNotifier,
                    builder: (context, position, _) => Text(
                      _fmt(position),
                      style: WowType.monoLabel(
                        10,
                        color: Colors.white.withValues(alpha: 0.78),
                        spacing: 0.8,
                      ),
                    ),
                  ),
                const Spacer(),
                AbLoopControl(
                  loop: _ab,
                  onMark: _markLoop,
                  onClear: () => _setState(_ab.clear),
                  enabled: !widget.isLive,
                ),
                const SizedBox(width: 10),
                if (!widget.isLive)
                  ValueListenableBuilder<double>(
                    valueListenable: _positionNotifier,
                    builder: (context, position, _) => Text(
                      '-${_fmt((_duration - position).clamp(0, _duration))}',
                      style: WowType.monoLabel(
                        10,
                        color: Colors.white.withValues(alpha: 0.45),
                        spacing: 0.8,
                      ),
                    ),
                  ),
              ],
            ),
            if (!widget.isLive) ...[const SizedBox(height: 6), _scrubber()],
            // 音量条与进度条等宽：挤在传输行的 104px 胶囊调起来太细，
            // 拉成整行之后和进度条同一操作尺度。
            if (!widget.isLive) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  _tool(
                    _muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    _toggleMute,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _VolumeBar(
                      value: _volume,
                      onChanged: _changeVolume,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                _tool(
                  _playbackRunning
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  _togglePlay,
                  big: true,
                ),
                if (!widget.isLive) ...[
                  const SizedBox(width: 6),
                  _tool(Icons.replay_10_rounded, () => _seekBy(-10)),
                  const SizedBox(width: 2),
                  _tool(Icons.forward_30_rounded, () => _seekBy(30)),
                ],
                const Spacer(),
                _lookChip(look, compact: compact),
                if (!compact) ...[
                  const SizedBox(width: 2),
                  PopupMenuButton<double>(
                    tooltip: '播放速度',
                    icon: const Icon(
                      Icons.speed,
                      color: Colors.white,
                      size: 20,
                    ),
                    onSelected: (v) async {
                      if (_voice?.active == true) await _stopDubbing();
                      await _player.setRate(v);
                    },
                    itemBuilder: (_) => [
                      for (final rate in [0.75, 1.0, 1.25, 1.5, 2.0])
                        PopupMenuItem(value: rate, child: Text('${rate}x')),
                    ],
                  ),
                  _tool(Icons.graphic_eq_rounded, _showEnhancementSheet),
                ] else
                  _tool(Icons.graphic_eq_rounded, _showEnhancementSheet),
                _tool(Icons.picture_in_picture_alt_rounded, _miniPlayer),
                _tool(
                  (_mobileFullscreen || _window.fullscreen)
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  _toggleFullscreen,
                ),
              ],
            ),
            _lookTrayView(look),
          ],
        ),
      ),
    );
  }

  /// The look chip sitting in the transport row: it names the current grade and
  /// opens the shelf, so a look is one tap away and never a settings trip.
  Widget _lookChip(VideoLook look, {required bool compact}) {
    final on = _lookTray || look.id != VideoLook.native.id;
    return Semantics(
      button: true,
      label: '画风，当前 ${look.label}',
      child: PressableLens(
        radius: 15,
        onTap: () => _setState(() => _lookTray = !_lookTray),
        selected: _lookTray,
        child: Container(
          height: 34,
          padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            color: on
                ? WowColors.accent.withValues(alpha: .16)
                : Colors.white.withValues(alpha: .06),
            border: Border.all(
              color: on
                  ? WowColors.accent.withValues(alpha: .52)
                  : Colors.white.withValues(alpha: .10),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                look.icon,
                size: 15,
                color: on
                    ? WowColors.accent
                    : Colors.white.withValues(alpha: .82),
              ),
              if (!compact) ...[
                const SizedBox(width: 6),
                Text(
                  look.label,
                  style: TextStyle(
                    fontSize: 11,
                    color: on
                        ? WowColors.accent
                        : Colors.white.withValues(alpha: .82),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _lookTrayView(VideoLook look) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240),
    curve: WowMotion.page,
    alignment: Alignment.topCenter,
    child: _lookTray
        ? Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LookChipBar(current: look, onSelect: _applyLook),
          )
        : const SizedBox(width: double.infinity, height: 0),
  );

  /// 胶片轨。这一层只递状态：取帧、缓存、章节、译配断点都不在播放器里。
  Widget _scrubber() {
    return ValueListenableBuilder<double>(
      valueListenable: _positionNotifier,
      builder: (context, position, _) => FilmRail(
      duration: _duration,
      position: position,
      abStart: _ab.a,
      abEnd: _ab.b,
      marks: _railMarks,
      onSeek: (s) => _seekTo(s),
      onScrubStart: () {
        _hideTimer?.cancel();
        if (!_hoverBar) _setState(() => _hoverBar = true);
      },
      onScrubEnd: () {
        // 让在途的读盘回包作废，再把预览收掉：松手之后轨上不该还挂着一张图。
        _previewSeq++;
        if (_previewBytes != null) _setState(() => _previewBytes = null);
        if (mounted) _reveal();
      },
      onPreview: _previewAt,
      preview: _previewBytes == null
          ? null
          : ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(
                _previewBytes!,
                gaplessPlayback: true,
                fit: BoxFit.cover,
              ),
            ),
      cursorChild: SpectrumThumb(
        bands: _voice?.active == true ? const [] : _level.bands,
      ),
      ),
    );
  }

  Widget _tool(
    IconData icon,
    VoidCallback onTap, {
    bool big = false,
    bool active = false,
  }) {
    return Semantics(
      button: true,
      label: icon == Icons.pause_rounded
          ? '暂停'
          : icon == Icons.play_arrow_rounded
          ? '播放'
          : icon == Icons.replay_10_rounded
          ? '后退十秒'
          : icon == Icons.forward_30_rounded
          ? '前进三十秒'
          : icon == Icons.fullscreen_rounded ||
                icon == Icons.fullscreen_exit_rounded
          ? '切换全屏'
          : icon == Icons.repeat_rounded
          ? (active ? 'AB 循环已开启' : '设置 AB 循环')
          : icon == Icons.picture_in_picture_alt_rounded
          ? '画中画或小窗'
          : icon == Icons.volume_off_rounded
          ? '取消静音'
          : '静音',
      child: Pressable(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: big
              ? const BoxDecoration(shape: BoxShape.circle, color: Colors.white)
              : null,
          child: Icon(
            icon,
            size: big ? 24 : 18,
            color: big
                ? Colors.black
                : active
                ? WowColors.accent
                : Colors.white.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }

  String _fmt(double s) {
    final total = s.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final sec = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = sec.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }
}

class _VolumeBar extends StatelessWidget {
  const _VolumeBar({required this.value, required this.onChanged});
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        return GestureDetector(
          onHorizontalDragUpdate: (d) =>
              onChanged((d.localPosition.dx / c.maxWidth * 100).clamp(0, 100)),
          onTapDown: (d) =>
              onChanged((d.localPosition.dx / c.maxWidth * 100).clamp(0, 100)),
          child: SizedBox(
            height: 16,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 2,
                  color: Colors.white.withValues(alpha: 0.18),
                ),
                FractionallySizedBox(
                  widthFactor: value / 100,
                  child: Container(
                    height: 2,
                    color: Colors.white.withValues(alpha: 0.8),
                  ),
                ),
                Positioned(
                  left: (c.maxWidth * value / 100 - 4).clamp(0, c.maxWidth - 8),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Ring extends StatefulWidget {
  const _Ring();
  @override
  State<_Ring> createState() => _RingState();
}

class _RingState extends State<_Ring> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Transform.rotate(
        angle: _c.value * 6.283,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: SweepGradient(
              colors: [Colors.transparent, WowColors.accent, WowColors.accent2],
            ),
          ),
          child: Center(
            child: Container(
              width: 26,
              height: 26,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
