part of 'player_screen.dart';

extension _PlayerContent on _PlayerScreenState {
  Future<void> _markLoop() async {
    if (widget.isLive || _duration <= 0) {
      _message('直播或不可定位的媒体不支持 AB 循环');
      return;
    }
    try {
      if (_voice?.active == true) await _stopDubbing();
      final text = _ab.mark(_position);
      _setState(() {});
      _message(
        '$text${_ab.enabled ? ' · ${playbackTime(_ab.a!)}—${playbackTime(_ab.b!)}' : ''}',
      );
    } catch (e) {
      _message(e is FormatException ? e.message : '循环点设置失败');
    }
    _reveal();
  }

  Future<void> _saveFrame() async {
    if (_savingFrame || widget.item.kind == MediaKind.audio || !_ready) return;
    _savingFrame = true;
    final voice = _voice?.active == true ? _voice : null;
    final resume = voice != null ? !voice.paused : _playing;
    _hoverBar = true;
    _hideTimer?.cancel();
    final note = TextEditingController();
    try {
      if (voice != null && !voice.paused) await voice.togglePause();
      await _player.pause();
      final at = _player.state.position.inMilliseconds / 1000;
      final image = await _player.screenshot(format: 'image/jpeg');
      if (!mounted) return;
      if (image == null) throw const FormatException('当前画面无法截取，请等待画面加载');
      await FrameBookmarks.validateImage(image);
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('收藏 ${playbackTime(at)} 的画面'),
          content: SizedBox(
            width: 580,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 240,
                    child: Image.memory(image, fit: BoxFit.contain),
                  ),
                  TextField(
                    controller: note,
                    maxLength: 2000,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: '备注（可选）'),
                  ),
                  const Text('仅保存在本机，不发送给 AI 服务，不修改影片。'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('收藏精彩帧'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await FrameBookmarks.I.add(widget.item, at, image, note: note.text);
        unawaited(_loadRailMarks());
        // 收藏完就说清楚它在哪：一条能点的提示，比让人事后去设置里翻省事。
        _message(
          '精彩帧已收藏至本机',
          action: SnackBarAction(label: '查看', onPressed: _showFrames),
        );
      }
    } catch (e) {
      _message(e is FormatException ? e.message : '画面收藏失败，请检查本机存储');
    } finally {
      note.dispose();
      _savingFrame = false;
      _hoverBar = false;
      if (mounted) {
        if (resume && _foreground) {
          if (voice?.active == true && voice!.paused) {
            await voice.togglePause();
          } else {
            await _player.play();
          }
        }
        _reveal();
      }
    }
  }

  Future<void> _showFrames() async {
    await showFrameBookmarks(
      context,
      itemId: widget.item.id,
      onSelect: widget.isLive
          ? null
          : (frame) {
              _seekTo(frame.seconds);
            },
    );
    if (mounted) _reveal();
  }

  Future<Uint8List?> _captureAiFrame() async {
    if (_capturingAiFrame) throw const FormatException('上一张画面仍在处理，请稍后再试');
    _capturingAiFrame = true;
    try {
      final raw = await _player.screenshot(format: 'image/jpeg');
      if (!mounted || !_watchAi.active) return null;
      return await reduceWatchFrame(raw);
    } finally {
      _capturingAiFrame = false;
    }
  }

  /// 打开/关闭小映浮窗。影片不暂停——这正是它和原来那个弹层的区别。
  Future<void> _toggleCompanion() async {
    if (_companionOpen) {
      _closeCompanion();
      return;
    }
    if (_voice?.active == true) await _stopDubbing();
    if (!mounted) return;
    _setState(() {
      _companionOpen = true;
      _companionCollapsed = false;
    });
    _reveal();
  }

  /// 收起只是收窗口：会话、回答、缓存都留着，片子继续放。
  void _closeCompanion() {
    if (!_companionOpen) return;
    _setState(() {
      _companionOpen = false;
      _companionCollapsed = false;
    });
  }

  Future<void> _importSubtitle() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: SubtitleFiles.extensions,
      );
      if (file == null || !mounted) return;
      if ((await file.length() ?? 67108865) > 64 * 1024 * 1024) {
        throw const FormatException('字幕文件不能超过 64 MiB');
      }
      if (file.path != null) {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(File(file.path!).uri.toString(), title: file.name),
        );
      } else {
        final text = utf8
            .decode(await file.readAsBytes())
            .replaceFirst('\uFEFF', '');
        await _player.setSubtitleTrack(
          SubtitleTrack.data(text, title: file.name),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException ? e.message : '字幕导入失败，请检查格式、编码和文件访问权限',
            ),
          ),
        );
      }
    }
  }

  Future<void> _nearbySubtitles() async {
    try {
      final files = [
        ...await SubtitleCache().list(widget.item),
        ...await SubtitleFiles.discover(
          _target?.locator ?? widget.item.locator,
        ),
      ];
      if (!mounted) return;
      if (files.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未发现同名本机旁车字幕，可选择内嵌轨道、导入文件或搜索在线字幕')),
        );
        return;
      }
      final selected = await showDialog<LocalSubtitle>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('缓存与同目录字幕'),
          children: [
            for (final file in files)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, file),
                child: Text(file.name),
              ),
          ],
        ),
      );
      if (selected != null && mounted) {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(
            File(selected.path).uri.toString(),
            title: selected.name,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取同目录字幕，请检查目录权限')));
      }
    }
  }

  Future<void> _findSubtitle() async {
    final result = await findSubtitle(context, widget.item);
    if (result == null || !mounted) return;
    try {
      final saved = await SubtitleCache().save(
        widget.item,
        result.text,
        language: result.language,
      );
      if (mounted) {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(
            File(saved.path).uri.toString(),
            title: result.title,
            language: result.language,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        await _player.setSubtitleTrack(
          SubtitleTrack.data(
            result.text,
            title: result.title,
            language: result.language,
          ),
        );
      }
    }
  }

  Future<void> _selectSubtitle() async {
    final tracks = _player.state.tracks.subtitle;
    final track = await showDialog<SubtitleTrack>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择字幕轨道'),
        children: [
          for (final t in tracks)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, t),
              child: Text(
                t.id == 'no'
                    ? '关闭原字幕'
                    : t.id == 'auto'
                    ? '自动选择'
                    : '${t.title ?? '字幕轨道 ${t.id}'}${t.language == null ? '' : ' · ${t.language}'}',
              ),
            ),
        ],
      ),
    );
    if (track != null && mounted) await _player.setSubtitleTrack(track);
  }

  void _applyLook(VideoLook look) {
    if (look.id == _prefs.look) {
      _setState(() => _lookTray = false);
      return;
    }
    unawaited(_prefs.setLook(look.id));
    _setState(() {});
    _message('画风 · ${look.label} —— ${look.blurb}');
    _reveal();
  }

  /// 精彩帧是异步的，而且多数片子一条都没有：读失败就当没有，绝不让播放页起不来。
  Future<void> _loadRailMarks() async {
    try {
      final frames = await FrameBookmarks.I.list(itemId: widget.item.id);
      if (!mounted) return;
      _frames = frames;
      _rebuildRailMarks();
    } catch (_) {}
  }

  /// 章节只有文件打开之后才拿得到（mpv 的 chapter-list 要等容器解析完），
  /// 所以它挂在 open 之后，不跟 initState 一起跑。
  Future<void> _loadChapters() async {
    try {
      final load = await loadChapters(widget.item, player: _player);
      if (!mounted || load.isEmpty) return;
      _chapters = load.chapters;
      _rebuildRailMarks();
    } catch (_) {}
  }

  /// 一条轨上两层：章节是灰色长线（在轨下方），精彩帧是琥珀短刻度（跨在轨上）。
  /// 200 条是绘制预算，不是产品上限——轨上同时出现 5000 根刻度只是噪声。
  void _rebuildRailMarks() {
    if (!mounted) return;
    _setState(() {
      _railMarks = [
        ...chapterMarks(_chapters),
        for (final f in _frames.take(200))
          RailMark(seconds: f.seconds, label: f.title),
      ];
    });
  }

  /// 拖动时向 trickplay 缓存要这一桶的图。
  ///
  /// 读盘是异步的：用序号丢掉过期回包，否则快速拖动时旧帧会盖掉新帧。
  /// 缓存里没有这一桶就传 null——轨上宁可不显示，也不显示错的那一秒。
  Future<void> _previewAt(double seconds) async {
    final seq = ++_previewSeq;
    final bytes = await TrickplayReader.I.at(widget.item, seconds);
    if (!mounted || seq != _previewSeq) return;
    if (identical(bytes, _previewBytes)) return;
    _setState(() => _previewBytes = bytes);
  }

}
