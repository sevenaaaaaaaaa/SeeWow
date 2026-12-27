import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../agent/agent_controller.dart';
import 'shake_refresh.dart';
import '../data/iptv_store.dart';
import '../data/online_source_store.dart';
import '../data/library_store.dart';
import '../design/cinema_widgets.dart';
import '../design/liquid_glass.dart';
import '../design/liquid_nav.dart';
import '../design/render_performance.dart';
import '../design/tokens.dart';
import '../design/skin_surface.dart';
import '../domain/library_intelligence.dart';
import '../domain/media_item.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_task.dart';
import '../downloads/downloads_view.dart';
import '../features/agent_view.dart';
import '../features/detail_view.dart';
import '../features/home_view.dart';
import '../features/frame_bookmarks_view.dart';
import '../features/library_view.dart';
import '../features/live_view.dart';
import '../playback/line_quality.dart';
import '../playback/work_launcher.dart';
import '../sources/online_feed.dart';
import '../sources/online_vod_service.dart';
import '../sources/work_aggregator.dart';
import '../features/work_detail_view.dart';
import '../features/settings_view.dart';
import '../features/short_drama_view.dart';
import '../features/online_source_view.dart';
import '../features/sources_view.dart';
import '../playback/frame_bookmarks.dart';
import '../playback/player_screen.dart';
import '../remote/remote_hub.dart';
import '../remote/remote_server.dart';
import '../sources/public_domain_library.dart';
import '../sources/source_scanner.dart';

enum Section {
  home,
  shortDramas,
  library,
  collections,
  sources,
  agent,
  live,
  online,
  settings,
  music,
}

const _destinations = [
  (Section.home, Icons.space_dashboard_outlined, '为你放映'),
  (Section.shortDramas, Icons.movie_filter_outlined, '短剧'),
  (Section.library, Icons.video_library_outlined, '媒体库'),
  (Section.collections, Icons.bookmarks_outlined, '我的片单'),
  (Section.sources, Icons.hub_outlined, '片源与订阅'),
  (Section.agent, Icons.auto_awesome_outlined, '影院 Agent'),
  (Section.live, Icons.sensors_rounded, '直播'),
  (Section.online, Icons.travel_explore_rounded, '在线源'),
  (Section.music, Icons.library_music_outlined, '音乐库'),
  (Section.settings, Icons.settings_outlined, '设置'),
];

/// A group heading inside a glass sheet.
class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
    child: Text(text, style: WowType.monoLabel(9.5, spacing: 1.6)),
  );
}

/// 侧栏与命令面板的分组目录：按「发现 / 我的 / 管理」分层，不再十条平铺。
const _navGroups = [
  (
    '观看与发现',
    [Section.home, Section.online, Section.shortDramas, Section.live],
  ),
  (
    '我的影院',
    [Section.library, Section.collections, Section.music, Section.agent],
  ),
  (
    '片源与设置',
    [Section.sources, Section.settings],
  ),
];

/// 「更多」面板里的二级频道与管理项元信息。
const _moreChannels = [
  (Section.shortDramas, '短剧', '竖屏与快节奏连播', Icons.movie_filter_outlined),
  (Section.live, '直播', '电视与 IPTV 频道', Icons.sensors_rounded),
  (Section.collections, '我的片单', '自定义与 AI 合集', Icons.bookmarks_outlined),
  (Section.music, '音乐库', '无损与本地曲库', Icons.library_music_outlined),
];

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.store,
    required this.iptv,
    required this.online,
  });
  final LibraryStore store;
  final IPTVStore iptv;
  final OnlineSourceStore online;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _ShellBridgeHost implements RemoteBridgeHost {
  _ShellBridgeHost(this.shell);
  final _AppShellState shell;

  @override
  List<MediaItem> get bridgeItems => shell._store.items;

  @override
  Future<MediaItem?> bridgeItem(String id) async =>
      shell._store.items.where((item) => item.id == id).firstOrNull;

  @override
  Future<MediaItem> bridgePrepare(MediaItem item) => SourceScanner().prepare(
    item,
    shell._store.sources.where((s) => s.id == item.sourceId).firstOrNull,
  );
}

class _ShellRemoteLibrary implements RemoteLibraryHost {
  _ShellRemoteLibrary(this.shell);
  final _AppShellState shell;

  @override
  Future<List<RemoteLibraryItem>> remoteItems() async => [
    for (final item in shell._store.items)
      RemoteLibraryItem(
        id: item.id,
        title: item.displayTitle,
        year: item.year ?? 0,
        kind: item.kind.name,
        duration: item.duration.round(),
      ),
  ];

  @override
  Future<bool> remoteOpen(String id) async {
    final matches = shell._store.items.where((item) => item.id == id);
    if (matches.isEmpty) return false;
    shell._play(matches.first);
    return true;
  }
}

class _AppShellState extends State<AppShell> {
  Section _section = Section.home;
  late AgentController _agent;
  OnlineFeedController? _onlineFeed;
  FilmCollection? _collection;
  WatchFilter _watch = WatchFilter.all;
  MediaKind? _kind;
  String _query = '';
  int _libraryKey = 0;
  bool _playerOpen = false;
  late final LibraryStore _spaceStore;
  late final DownloadManager _downloads;
  bool _inSpace = false;
  LibraryStore get _store => _inSpace ? _spaceStore : widget.store;

  late final RefreshGestureGate _shakeGate;
  late final ShakeRefreshController _shaker;
  StreamSubscription<AccelerometerEvent>? _accel;
  _WindowShakeListener? _windowShake;
  @override
  void initState() {
    super.initState();
    _spaceStore = LibraryStore(space: 2);
    final scanner = SourceScanner();
    _spaceStore.scanner = scanner.scan;
    _spaceStore
        .load()
        .then((_) async {
          await _spaceStore.hydrateCredentials(scanner.headersFor);
          if (mounted) setState(() {});
        })
        .catchError((Object error) {
          debugPrint('space library unavailable: $error');
        });
    _downloads = DownloadManager(
      resolver: (id) async {
        final item = _store.items.where((i) => i.id == id).firstOrNull;
        if (item == null) return null;
        final source = _store.sources
            .where((s) => s.id == item.sourceId)
            .firstOrNull;
        return ResolvedMedia(await scanner.prepare(item, source), source);
      },
    );
    _downloads.load().catchError((Object error) {
      debugPrint('downloads unavailable: $error');
    });
    RemoteHub.instance.library = _ShellRemoteLibrary(this);
    RemoteServer.instance.bridgeHost = _ShellBridgeHost(this);
    _agent = AgentController(_store);
    _agent.load().catchError((Object e) {
      debugPrint('Agent history unavailable');
    });
    final liteVisuals = RenderPerformance.liteVisuals;
    _onlineFeed = OnlineFeedController(
      widget.online,
      _store,
      _agent,
      // 流畅节能 / Windows 集显模式下限制并发连接，避免首帧与多站 TLS/JSON 争夺主线程。
      service: OnlineVodService(concurrency: liteVisuals ? 4 : 8),
    );
    _wireShake();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _launch();
      if (liteVisuals && !Platform.environment.containsKey('FLUTTER_TEST')) {
        Future<void>.delayed(
          const Duration(milliseconds: 250),
          () => _onlineFeed?.refresh(),
        );
      } else {
        _onlineFeed?.refresh();
      }
    });
  }

  /// Shake-to-refresh: a real accelerometer on phones, a shaken window on the
  /// desktop, and no gesture at all where neither exists.
  void _wireShake() {
    _shakeGate = RefreshGestureGate();
    // Widget tests must never open a real sensor or window listener: the
    // platform implementation installs timers that keep pumpAndSettle waiting.
    final underTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (underTest) {
      _shaker = ShakeRefreshController(
        gate: _shakeGate,
        onRefresh: _shakeRefresh,
      );
      return;
    }
    final surface = shakeSurfaceFor(
      isMobile: Platform.isAndroid || Platform.isIOS,
      isDesktop: Platform.isMacOS || Platform.isWindows || Platform.isLinux,
      sensorsAvailable: Platform.isAndroid || Platform.isIOS,
    );
    _shaker = ShakeRefreshController(
      gate: _shakeGate,
      detector: ReversalShakeDetector(
        // Pixels for a window drag, m/s² for a phone.
        minAmplitude: surface == ShakeSurface.window ? 48 : 14,
      ),
      onRefresh: _shakeRefresh,
    );
    if (surface == ShakeSurface.accelerometer) {
      // 20 ms sampling: the detector needs four or five samples inside
      // 1.1 s, and the package default (200 ms) only provides five.
      _accel = accelerometerEventStream(
        samplingPeriod: SensorInterval.gameInterval,
      ).listen((event) {
        _shaker.feed(event.x, DateTime.now());
      });
    } else if (surface == ShakeSurface.window) {
      final listener = _WindowShakeListener(
        (x, at) => _shaker.feed(x, at),
      );
      windowManager.addListener(listener);
      _windowShake = listener;
    }
  }

  /// Loads the bundled public-domain titles so a new install has something to
  /// play before any source is configured.
  Future<void> _loadSamples() async {
    final added = await _store.addItems(buildPublicDomainItems());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added == 0 ? '示例片库已经载入过了' : '已载入 $added 部免版权影片',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
    setState(() {});
  }

  Future<void> _shakeRefresh() async {
    if (!mounted) return;
    await _store.refreshAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('片库已刷新'), duration: Duration(seconds: 1)),
    );
  }

  @override
  void dispose() {
    _accel?.cancel();
    if (_windowShake != null) windowManager.removeListener(_windowShake!);
    _shaker.dispose();
    _onlineFeed?.dispose();
    _agent.dispose();
    super.dispose();
  }

  /// 从首页/媒体库货架点开在线条目：把同名片名的候选合并成一个作品，
  /// 弹作品详情选线路。与在线源页的打开方式保持一致。
  void _openOnlineHit(OnlineSearchHit hit) {
    final feed = _onlineFeed?.feed;
    final pool = [
      if (feed != null) ...feed.heroPicks,
      if (feed != null) ...feed.hotPicks,
      if (feed != null) ...feed.picks,
      if (feed != null) ...feed.dramaPicks,
      if (_onlineFeed != null) ..._onlineFeed!.catalogAll,
    ];
    final key = WorkAggregator.normalizeTitle(hit.item.name);
    final same = pool
        .where((h) => WorkAggregator.normalizeTitle(h.item.name) == key)
        .toList();
    if (same.isEmpty) same.add(hit);
    final works = WorkAggregator().group(same, local: _store.items);
    if (works.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => WorkDetailView(
        work: works.first,
        launcher: WorkLauncher(
          probe: const HttpLineProbe(),
          memory: LineMemory.shared,
        ),
        onPlay: (item) {
          Navigator.of(dialogContext).pop();
          _playLive(item, live: false);
        },
      ),
    );
  }

  void _select(Section s) => setState(() {
    _section = s;
    if (s == Section.library) {
      _collection = null;
      _watch = WatchFilter.all;
      _kind = null;
      _query = '';
      _libraryKey++;
    }
  });
  void _library({
    FilmCollection? collection,
    WatchFilter watch = WatchFilter.all,
    String query = '',
    MediaKind? kind,
  }) => setState(() {
    _section = Section.library;
    _collection = collection;
    _watch = watch;
    _query = query;
    _kind = kind;
    _libraryKey++;
  });
  void _run(String prompt) {
    _select(Section.agent);
    if (prompt.isNotEmpty) _agent.run(prompt);
  }

  void _toggleSpace() {
    setState(() {
      _inSpace = !_inSpace;
      _section = Section.home;
      _collection = null;
      _agent = AgentController(_store);
      // 换空间就是换了一份口味与历史：在线内容墙跟着空间重建。
      // 解耦空间保留 NSFW 隔离区的查看入口；主空间永远干净。
      _onlineFeed?.dispose();
      _onlineFeed = OnlineFeedController(
        widget.online,
        _store,
        _agent,
        service: OnlineVodService(
          concurrency: RenderPerformance.liteVisuals ? 4 : 8,
        ),
        allowNsfw: true,
      );
    });
    _agent.load().catchError((Object error) {
      debugPrint('Agent history unavailable');
    });
    _onlineFeed?.refresh();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_inSpace ? '已进入解耦空间' : '已回到主空间'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _enterSpace() {
    if (!_inSpace) _toggleSpace();
  }

  /// 「更多」抽屉：固定第五席单击直达，按「频道」宫格与「影院管理」分组。
  Future<void> _showMore() async {
    final phone = MediaQuery.sizeOf(context).width < 620;
    final choice = await showGlassSheet<Object>(
      context: context,
      builder: (sheet) => GlassSheet(
        title: '更多',
        subtitle: '频道与影院管理',
        children: [
          const _SheetLabel('频道'),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
            child: LayoutBuilder(
              builder: (context, c) {
                final cardWidth = (c.maxWidth - 10) / 2;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final item in _moreChannels)
                      SizedBox(
                        width: cardWidth,
                        child: _moreChannelTile(
                          sheet,
                          section: item.$1,
                          title: item.$2,
                          subtitle: item.$3,
                          icon: item.$4,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          const _SheetLabel('影院与管理'),
          _sheetRow(
            sheet,
            Section.sources,
            '片源与订阅',
            Icons.hub_outlined,
            selected: _section == Section.sources,
          ),
          _sheetAction(sheet, 'watchlist', '我的待看', Icons.bookmark_border),
          _sheetAction(
            sheet,
            'downloads',
            '离线缓存',
            Icons.download_for_offline_outlined,
          ),
          _sheetRow(
            sheet,
            Section.settings,
            '设置',
            Icons.settings_outlined,
            selected: _section == Section.settings,
          ),
          if (phone) ...[
            const SizedBox(height: 4),
            _sheetAction(sheet, 'refresh', '刷新片库', Icons.refresh),
            _sheetAction(
              sheet,
              'space',
              _inSpace ? '回到主空间' : '进入解耦空间',
              Icons.layers_outlined,
            ),
          ],
        ],
      ),
    );
    if (!mounted) return;
    if (choice is Section) {
      _select(choice);
    } else if (choice == 'watchlist') {
      _library(watch: WatchFilter.watchlist);
    } else if (choice == 'downloads') {
      await _openDownloads();
    } else if (choice == 'refresh') {
      await _refreshLibrary();
    } else if (choice == 'space') {
      _toggleSpace();
    }
  }

  Widget _moreChannelTile(
    BuildContext sheet, {
    required Section section,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final active = _section == section;
    return PressableLens(
      radius: 16,
      semanticLabel: title,
      selected: active,
      onTap: () => Navigator.pop(sheet, section),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: active
              ? WowColors.accent.withValues(alpha: 0.14)
              : WowColors.wash(0.05),
          border: Border.all(
            color: active
                ? WowColors.accent.withValues(alpha: 0.42)
                : WowColors.wash(0.09),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: active
                    ? WowColors.accent.withValues(alpha: 0.20)
                    : WowColors.wash(0.07),
              ),
              child: Icon(
                icon,
                size: 18,
                color: active ? WowColors.accent : WowColors.text,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: active ? WowColors.accent : WowColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, color: WowColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetRow(
    BuildContext sheet,
    Section section,
    String label,
    IconData icon, {
    bool selected = false,
  }) {
    return PressableLens(
      radius: 16,
      semanticLabel: label,
      selected: selected,
      onTap: () => Navigator.pop(sheet, section),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(
              icon,
              size: 18,
              color: selected ? WowColors.accent : WowColors.muted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: WowType.body(
                  14,
                  color: selected ? WowColors.accent : WowColors.text,
                ),
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: WowColors.faint),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  Widget _sheetAction(
    BuildContext sheet,
    String key,
    String label,
    IconData icon,
  ) {
    return PressableLens(
      radius: 16,
      semanticLabel: label,
      onTap: () => Navigator.pop(sheet, key),
      child: SizedBox(
        height: 50,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(icon, size: 18, color: WowColors.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: WowType.body(14))),
            Icon(Icons.chevron_right, size: 16, color: WowColors.faint),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  /// One refresh path for the header button and the sheet row.
  Future<void> _refreshLibrary() async {
    await _store.refreshAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('片库已刷新'), duration: Duration(seconds: 1)),
    );
  }

  void _open(MediaItem item) => Navigator.of(context).push(
    GlassPageRoute<void>(
      builder: (_) => DetailView(
        item: _store.current(item),
        store: _store,
        onPlay: _play,
        downloads: _downloads,
      ),
    ),
  );
  void _play(MediaItem item) => _playLive(_store.current(item), live: false);

  /// Opens one saved frame: finds the film it came from and starts there.
  /// 影片已经不在片库里时不假装能播，直接说清楚。
  void _openFrame(FrameBookmark frame) {
    for (final item in _store.items) {
      if (item.id == frame.itemId) {
        _playLive(_store.current(item), live: false, startAt: frame.seconds);
        return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('这张精彩帧所属的影片已不在片库')),
    );
  }

  Future<void> _openFrames() =>
      showFrameBookmarks(context, onOpen: _openFrame);
  /// Plays a short-drama queue from [index] and rolls on to the next episode
  /// when the current one ends.
  void _playDramaQueue(List<MediaItem> queue, int index) {
    if (queue.isEmpty || index >= queue.length) return;
    _playLive(queue[index], live: false, queue: queue, index: index);
  }

  Future<void> _playLive(
    MediaItem item, {
    bool live = true,
    List<MediaItem>? queue,
    int index = 0,
    double? startAt,
  }) async {
    if (_playerOpen) return;
    _playerOpen = true;
    _shakeGate.playing = true;
    var advanced = false;
    try {
      final result = await Navigator.of(context).push<bool>(
        GlassPageRoute<bool>(
          builder: (_) => PlayerScreen(
            item: item,
            startAt: startAt,
            isLive: live,
            resolve: live
                ? null
                : (i) async {
                    if (Uri.tryParse(i.locator)?.scheme == 'file') return i;
                    final offline = _downloads.pathFor(i.id);
                    if (offline != null) {
                      return i.copyWith(
                        locator: Uri.file(offline).toString(),
                        httpHeaders: const {},
                      );
                    }
                    return SourceScanner().prepare(
                      i,
                      _store.sources
                          .where((s) => s.id == i.sourceId)
                          .firstOrNull,
                    );
                  },
            onProgress: live
                ? null
                : (position, duration) {
                    _store.updatePosition(item, position, duration);
                  },
            // The player closes itself and reports `true`; anything else
            // (a user who pressed back, a sheet on top) must not roll on.
            onCompleted: queue == null || index + 1 >= queue.length
                ? null
                : () => advanced = true,
          ),
        ),
      );
      if (result != true) advanced = false;
    } finally {
      // 进度默认 20 秒节流落盘；关掉播放器时补写一次，退出应用也不丢。
      await _store.flushProgress();
      _playerOpen = false;
      _shakeGate.playing = false;
      _shakeGate.markInteraction();
      if (mounted && advanced && queue != null && index + 1 < queue.length) {
        unawaited(
          _playLive(
            queue[index + 1],
            live: false,
            queue: queue,
            index: index + 1,
          ),
        );
      }
    }
  }

  Future<void> _playDownload(DownloadTask task) async {
    final file = task.filePath;
    if (file == null || !File(file).existsSync()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('缓存文件已不在，请重新缓存；不会回落到联网播放')),
        );
      }
      return;
    }
    final item = _store.items.where((i) => i.id == task.itemId).firstOrNull;
    final local = (item ??
            MediaItem(
              id: task.itemId,
              sourceId: task.sourceId,
              kind: MediaKind.movie,
              title: task.title,
              locator: Uri.file(file).toString(),
            ))
        .copyWith(locator: Uri.file(file).toString(), httpHeaders: const {});
    // Straight to the player: going through _play() would re-read the library
    // copy and hand the remote locator to the decoder.
    unawaited(_playLive(local, live: false));
  }

  void _launch() {
    if (!mounted) return;
    final launch = Platform.environment['SEEWOW_LAUNCH'];
    if (launch == 'movies' || launch == 'tv') {
      _library(kind: launch == 'movies' ? MediaKind.movie : MediaKind.episode);
      return;
    }
    final section = Section.values.where((s) => s.name == launch).firstOrNull;
    if (section != null) _select(section);
    if (launch == 'detail' && _store.items.isNotEmpty) {
      _open(_store.movies.firstOrNull ?? _store.items.first);
    }
    if (launch == 'play' && _store.items.isNotEmpty) {
      _play(_store.movies.firstOrNull ?? _store.items.first);
    }
    if (launch == 'playweb') {
      final i = _store.items
          .where((i) => i.locator.startsWith('http'))
          .firstOrNull;
      if (i != null) _play(i);
    }
    if (launch == 'liveplay' && widget.iptv.channels.isNotEmpty) {
      final c = widget.iptv.channels.first;
      _playLive(
        MediaItem(
          id: c.id,
          sourceId: c.playlistId,
          kind: MediaKind.other,
          title: c.name,
          locator: c.url,
        ),
      );
    }
  }

  /// ⌘K opens search; ⌘1…⌘5 stand on a seat.
  ///
  /// The five seat shortcuts live here rather than in the tab bar so they work
  /// from any screen, and they route through [_navSelect], which means the
  /// overflow seat behaves exactly like a tap.
  Map<ShortcutActivator, VoidCallback> get _shortcuts {
    final map = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _search,
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
    };
    const digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ];
    for (var i = 0; i < digits.length; i++) {
      final seat = i;
      map[SingleActivator(digits[i], meta: true)] = () => _navSelect(seat);
      map[SingleActivator(digits[i], control: true)] = () => _navSelect(seat);
    }
    return map;
  }

  /// One entry point for the cache page, so the empty state can send the user
  /// to the library instead of straight back to where they came from.
  Future<void> _openDownloads() async {
    await showDownloads(
      context,
      manager: _downloads,
      onPlay: _playDownload,
      onBrowse: () {
        Navigator.of(context).maybePop();
        _library();
      },
    );
  }

  Future<void> _search() async {
    final selection = await showDialog<Object>(
      context: context,
      builder: (_) => _CommandPalette(store: _store, commands: _paletteCommands),
    );
    if (!mounted) return;
    if (selection is MediaItem) _open(selection);
    if (selection is Section) _select(selection);
    if (selection is _PaletteCommand) {
      await selection.run(context);
      return;
    }
    if (selection is String) _library(query: selection);
  }

  /// Settings that live in a dialog, plus the cache page, offered where the
  /// user already is. No destination is invented: each entry opens the dialog
  /// the settings page opens.
  List<_PaletteCommand> get _paletteCommands => [
    _PaletteCommand(
      label: '离线缓存',
      icon: Icons.download_for_offline_outlined,
      run: (_) async => _openDownloads(),
    ),
    for (final c in wowSettingsCommands())
      _PaletteCommand(
        label: c.label,
        icon: c.icon,
        run: (context) async => c.open(context),
      ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // `online` 也要听：首页与「片源」页上的「内置 N 个站点」是异步铺完才有数的。
    listenable: Listenable.merge([
      widget.store,
      _spaceStore,
      _agent,
      widget.online,
    ]),
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width;
      final sidebar = width >= 1180;
      final rail = width >= 760 && !sidebar;
      return _ShellShortcuts(
        bindings: _shortcuts,
        child: Scaffold(
          backgroundColor: WowColors.ink,
          body: SkinCanvas(
            child: SafeArea(
              child: Row(
                children: [
                  if (sidebar || rail) _navigation(rail),
                  Expanded(
                    child: Column(
                      children: [
                        // 桌面（≥760，有侧栏/导航条）不再有独立的顶部黑杠：
                        // 就几个动作按钮却常驻一整行，占掉 68px 还切断了
                        // 主视觉。动作并入侧栏（搜索在 logo 位，功能在底行）；
                        // 手机没有侧栏，这行标题 + 图标是唯一骨架，保留。
                        if (width < 760)
                        Container(
                          height: 68,
                          padding: EdgeInsets.symmetric(
                            horizontal: width < 760 ? 16 : 32,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: WowColors.line),
                            ),
                          ),
                          child: Row(
                            children: [
                              // The section name used to appear only from
                              // 760 px up — exactly the width where the user
                              // least needs it. On a phone the header has room
                              // for a title and one icon; that is what it shows.
                              Text(
                                _mobileTitle(_section),
                                style: WowType.display(
                                  width < 620 ? 18 : 20,
                                  FontWeight.w500,
                                  spacing: -.5,
                                  height: 1.05,
                                ),
                              ),
                              const SizedBox(width: 18),
                              if (width >= 620)
                                Expanded(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 390,
                                      ),
                                      child: PressableLens(
                                        radius: 99,
                                        onTap: _search,
                                        semanticLabel: '搜索你的影院',
                                        child: LiquidGlass(
                                          radius: 99,
                                          edge: .26,
                                          lifted: false,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 12,
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.search,
                                                size: 17,
                                                color: WowColors.muted,
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  '搜索你的影院',
                                                  style: WowType.body(
                                                    12.5,
                                                    color: WowColors.muted,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                Platform.isMacOS
                                                    ? '⌘K'
                                                    : 'Ctrl K',
                                                style: WowType.monoLabel(9.5),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const Spacer(),
                              if (width < 620)
                                IconButton(
                                  tooltip: '搜索（⌘K）',
                                  onPressed: _search,
                                  icon: const Icon(Icons.search, size: 20),
                                ),
                              if (width >= 620) ...[
                                ActionChip(
                                  avatar: Icon(
                                    _inSpace
                                        ? Icons.layers_rounded
                                        : Icons.home_work_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    _inSpace ? '解耦空间' : '主空间',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  onPressed: _toggleSpace,
                                ),
                                const SizedBox(width: 6),
                                IconButton(
                                  tooltip: '刷新片库',
                                  onPressed: _store.scanning
                                      ? null
                                      : _refreshLibrary,
                                  icon: _store.scanning
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.refresh, size: 19),
                                ),
                              ],
                              const SizedBox(width: 2),
                              ListenableBuilder(
                                listenable: _downloads,
                                builder: (context, _) {
                                  final active = _downloads.activeCount;
                                  return IconButton(
                                    tooltip: '离线缓存',
                                    onPressed: () => _openDownloads(),
                                    icon: active > 0
                                        ? Badge.count(
                                            count: active,
                                            child: const Icon(
                                              Icons.downloading,
                                              size: 20,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.download_for_offline_outlined,
                                            size: 20,
                                          ),
                                  );
                                },
                              ),
                              if (width < 760)
                                IconButton(
                                  tooltip: '设置',
                                  onPressed: () => _select(Section.settings),
                                  icon: const Icon(
                                    Icons.settings_outlined,
                                    size: 20,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (_inSpace)
                          Container(
                            width: double.infinity,
                            padding: EdgeInsets.symmetric(
                              horizontal: width < 760 ? 16 : 32,
                              vertical: 6,
                            ),
                            color: WowColors.panel,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.layers_outlined,
                                  size: 15,
                                  color: WowColors.accent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '解耦空间 · 独立文件夹与片库，与主空间互不影响',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: WowColors.muted,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: _toggleSpace,
                                  child: const Text('返回主空间'),
                                ),
                              ],
                            ),
                          ),
                        if (_store.scanning)
                          const LinearProgressIndicator(minHeight: 2),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 300),
                            switchInCurve: WowMotion.page,
                            switchOutCurve: Curves.easeOutCubic,
                            layoutBuilder: (current, previous) => Stack(
                              fit: StackFit.expand,
                              children: [
                                ...previous,
                                ?current,
                              ],
                            ),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, .014),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: KeyedSubtree(
                              key: ValueKey(_section),
                              child: _content(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: width >= 760 ? null : _liquidNav(),
        ),
      );
    },
  );
  String _mobileTitle(Section s) => switch (s) {
    Section.home => '首页',
    Section.online => '在线',
    Section.library => '片库',
    Section.agent => '助手',
    _ => _destinations.firstWhere((d) => d.$1 == s).$3,
  };

  /// 底部固定五席：首页 / 在线 / 片库 / 助手 / 更多。
  /// 五个席位永不变形、语义统一为两个汉字；点「更多」永远单击直达功能抽屉，
  /// 不再靠双击变形席位去猜二级入口。
  int get _navIndex => switch (_section) {
    Section.home => 0,
    Section.online => 1,
    Section.library => 2,
    Section.agent => 3,
    _ => 4,
  };

  void _navSelect(int n) {
    if (n == 4) {
      _showMore();
      return;
    }
    _select(
      const [Section.home, Section.online, Section.library, Section.agent][n],
    );
  }

  Widget _liquidNav() => SafeArea(
    top: false,
    minimum: const EdgeInsets.only(bottom: 6),
    child: LiquidTabBar(
      tabs: const [
        LiquidTab(
          label: '首页',
          icon: Icons.home_outlined,
          activeIcon: Icons.home_rounded,
        ),
        LiquidTab(
          label: '在线',
          icon: Icons.travel_explore_outlined,
          activeIcon: Icons.travel_explore_rounded,
        ),
        LiquidTab(
          label: '片库',
          icon: Icons.video_library_outlined,
          activeIcon: Icons.video_library_rounded,
        ),
        LiquidTab(
          label: '助手',
          icon: Icons.auto_awesome_outlined,
          activeIcon: Icons.auto_awesome,
        ),
        LiquidTab(
          label: '更多',
          icon: Icons.grid_view_outlined,
          activeIcon: Icons.grid_view_rounded,
          allowRetap: true,
        ),
      ],
      index: _navIndex,
      onSelect: _navSelect,
    ),
  );

  /// 侧栏底部功能行的四个动作。rail（窄导航条）下用 Wrap 折行。
  List<Widget> _sideActions() => [
    Tooltip(
      message: _inSpace ? '回到主空间' : '进入解耦空间',
      child: IconButton(
        visualDensity: VisualDensity.compact,
        onPressed: _toggleSpace,
        icon: Icon(
          _inSpace ? Icons.layers_rounded : Icons.home_work_outlined,
          size: 19,
          color: _inSpace ? WowColors.accent : null,
        ),
      ),
    ),
    Tooltip(
      message: '刷新片库',
      child: IconButton(
        visualDensity: VisualDensity.compact,
        onPressed: _store.scanning ? null : _refreshLibrary,
        icon: _store.scanning
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.refresh, size: 19),
      ),
    ),
    ListenableBuilder(
      listenable: _downloads,
      builder: (context, _) {
        final active = _downloads.activeCount;
        return IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '离线缓存',
          onPressed: _openDownloads,
          icon: active > 0
              ? Badge.count(
                  count: active,
                  child: const Icon(Icons.downloading, size: 19),
                )
              : const Icon(
                  Icons.download_for_offline_outlined,
                  size: 19,
                ),
        );
      },
    ),
    Tooltip(
      message: '我的待看',
      child: IconButton(
        visualDensity: VisualDensity.compact,
        onPressed: () => _library(watch: WatchFilter.watchlist),
        icon: const Icon(Icons.bookmark_border, size: 19),
      ),
    ),
  ];
  Widget _navigation(bool rail) => SizedBox(
    width: rail ? 76 : 210,
    child: SkinSurface(
      radius: 0,
      color: WowColors.shell,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 侧栏顶部：logo 没有信息量，这个位置给「搜索」——原顶部黑杠
          // 里唯一每天要用的动作。⌘K 快捷键不变，点这里同一条搜索流。
          Padding(
            padding: EdgeInsets.fromLTRB(rail ? 12 : 20, 20, 12, 20),
            child: PressableLens(
              radius: 99,
              onTap: _search,
              semanticLabel: '搜索你的影院',
              child: LiquidGlass(
                radius: 99,
                edge: .26,
                lifted: false,
                padding: EdgeInsets.symmetric(
                  horizontal: rail ? 0 : 14,
                  vertical: rail ? 0 : 12,
                ),
                child: SizedBox(
                  height: rail ? 42 : null,
                  width: rail ? 42 : null,
                  child: rail
                      ? Center(
                          child: Icon(
                            Icons.search,
                            size: 19,
                            color: WowColors.muted,
                          ),
                        )
                      : Row(
                          children: [
                            Icon(
                              Icons.search,
                              size: 17,
                              color: WowColors.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '搜索你的影院',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: WowColors.muted,
                                ),
                              ),
                            ),
                            Text(
                              Platform.isMacOS ? '⌘K' : 'Ctrl K',
                              style: WowType.monoLabel(9.5),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
          if (!rail)
            Padding(
              padding: const EdgeInsets.only(left: 24, bottom: 14),
              child: Text(
                '我的私人影院',
                style: TextStyle(fontSize: 11, color: WowColors.muted),
              ),
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: rail ? 12 : 14),
              children: [
                for (var g = 0; g < _navGroups.length; g++) ...[
                  if (!rail)
                    Padding(
                      padding: EdgeInsets.fromLTRB(12, g == 0 ? 0 : 12, 12, 6),
                      child: Text(
                        _navGroups[g].$1,
                        style: WowType.monoLabel(
                          9,
                          color: WowColors.fade(0.38),
                          spacing: 1.4,
                        ),
                      ),
                    )
                  else if (g > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Divider(height: 1, color: WowColors.line),
                    ),
                  for (final section in _navGroups[g].$2)
                    Builder(
                      builder: (context) {
                        final d = _destinations.firstWhere(
                          (item) => item.$1 == section,
                        );
                        final active = _section == d.$1;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Tooltip(
                            message: rail ? d.$3 : '',
                            child: Material(
                              color: active
                                  ? WowColors.accent.withValues(alpha: .11)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _select(d.$1),
                                child: SizedBox(
                                  height: 42,
                                  child: Row(
                                    mainAxisAlignment: rail
                                        ? MainAxisAlignment.center
                                        : MainAxisAlignment.start,
                                    children: [
                                      if (!rail) const SizedBox(width: 12),
                                      Icon(
                                        d.$2,
                                        size: 18,
                                        color: active
                                            ? WowColors.accent
                                            : WowColors.muted,
                                      ),
                                      if (!rail) ...[
                                        const SizedBox(width: 12),
                                        Text(
                                          d.$3,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: active
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: active
                                                ? WowColors.accent
                                                : WowColors.muted,
                                          ),
                                        ),
                                        const Spacer(),
                                        if (d.$1 == Section.agent &&
                                            _agent.busy)
                                          const SizedBox(
                                            width: 10,
                                            height: 10,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.5,
                                            ),
                                          ),
                                        const SizedBox(width: 12),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ],
            ),
          ),
          // 原顶部黑杠里的动作并入侧栏底部：空间切换 / 刷新 / 离线缓存 / 待看。
          // 连接片源不重复出现——「片源与订阅」就在导航里。
          Padding(
            padding: EdgeInsets.fromLTRB(rail ? 12 : 16, 2, rail ? 12 : 16, 12),
            child: rail
                ? Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: _sideActions(),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: _sideActions(),
                  ),
          ),
          if (!rail)
            Padding(
              padding: const EdgeInsets.all(18),
              child: CinemaPanel(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Eyebrow('LIBRARY STATUS'),
                    const SizedBox(height: 12),
                    Text(
                      '${_store.items.length} 部影片已入库',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 6,
                          color: _store.sourceErrors.isEmpty
                              ? WowColors.success
                              : WowColors.error,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _store.scanning
                                ? '正在同步片源'
                                : _store.sourceErrors.isEmpty
                                ? '${_store.sources.length} 个来源已添加'
                                : '${_store.sourceErrors.length} 个来源需要检查',
                            style: TextStyle(
                              fontSize: 10,
                              color: WowColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'CINEMA, MADE PERSONAL.',
                      style: TextStyle(
                        fontSize: 7,
                        letterSpacing: 1.2,
                        color: WowColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (rail) const SizedBox(height: 20),
        ],
      ),
    ),
  );
  Widget _content() => switch (_section) {
    Section.shortDramas => ShortDramaView(
      store: _store,
      onPlayQueue: _playDramaQueue,
      onSources: () => _select(Section.sources),
      onOnline: () => _select(Section.online),
      feed: _onlineFeed,
      onOpenOnline: _openOnlineHit,
    ),
    Section.music => LibraryView(
      key: const ValueKey('music'),
      store: _store,
      onOpen: _open,
      onPlay: _play,
      initialKind: MediaKind.audio,
      onSources: () => _select(Section.sources),
      onInteract: _shakeGate.markInteraction,
      downloads: _downloads,
    ),
    Section.home => HomeView(
      store: _store,
      onOpen: _open,
      onPlay: _play,
      onAgent: _run,
      onSources: () => _select(Section.sources),
      onOnline: () => _select(Section.online),
      onlineSites: widget.online.enabledSites.length,
      onLibrary: () => _library(),
      onLongPull: _inSpace ? null : _enterSpace,
      onInteract: _shakeGate.markInteraction,
      onSamples: _loadSamples,
      feed: _onlineFeed,
      onOpenOnline: _openOnlineHit,
    ),
    Section.library => LibraryView(
      key: ValueKey(_libraryKey),
      store: _store,
      onOpen: _open,
      onPlay: _play,
      initialText: _query,
      initialKind: _kind,
      initialWatch: _watch,
      collection: _collection,
      onSources: () => _select(Section.sources),
      onInteract: _shakeGate.markInteraction,
      downloads: _downloads,
      onFrames: _openFrames,
      feed: _onlineFeed,
      onOpenOnline: _openOnlineHit,
    ),
    Section.collections => CollectionsView(
      store: _store,
      onOpen: (c) => _library(collection: c),
      onAgent: () => _run('按我的口味生成片单'),
      onWatchlist: () => _library(watch: WatchFilter.watchlist),
    ),
    Section.sources => SourcesView(
      store: _store,
      iptv: widget.iptv,
      onAgent: _run,
      onOnline: () => _select(Section.online),
      onlineSites: widget.online.enabledSites.length,
    ),
    Section.agent => AgentView(agent: _agent, iptv: widget.iptv, onOpen: _open),
    Section.live => LiveView(store: widget.iptv, onPlay: _playLive),
    Section.online => OnlineSourceView(
      store: widget.online,
      iptv: widget.iptv,
      localItems: _store.items,
      onPlay: (item, {live = false}) => _playLive(item, live: live),
    ),
    Section.settings => SettingsView(
      agent: _agent,
      store: _store,
      downloads: _downloads,
      onOpenDownloads: _openDownloads,
      onConfigureAgent: () => configureAgent(context, _agent),
      onSources: () => _select(Section.sources),
      onOpenFrame: _openFrame,
    ),
  };
}

/// 壳层快捷键（⌘K / ⌘1–5）。
///
/// [CallbackShortcuts] 只有在焦点落在它子树里时才收键，而壳层里没有任何东西
/// 默认拿焦点——用户得先点一下页面，快捷键才灵。这里补一层 autofocus 的
/// [Focus]：壳层自己收焦点，页面里更深的输入框仍然优先。
class _ShellShortcuts extends StatelessWidget {
  const _ShellShortcuts({required this.bindings, required this.child});

  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: bindings,
    // autofocus 的 Focus 要在绑定的**里面**：键事件从焦点节点向上冒泡，
    // 放在外面这层绑定永远收不到。
    child: Focus(autofocus: true, child: child),
  );
}

/// One action offered by the palette.
class _PaletteCommand {
  const _PaletteCommand({
    required this.label,
    required this.icon,
    required this.run,
  });
  final String label;
  final IconData icon;
  final Future<void> Function(BuildContext) run;
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.store, required this.commands});
  final LibraryStore store;
  final List<_PaletteCommand> commands;
  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = LibraryQuery(text: _text.text)
        .apply(widget.store.items, widget.store.taste)
        .take(8)
        .toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                controller: _text,
                onChanged: (_) => setState(() {}),
                onSubmitted: (v) => Navigator.pop(context, v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: '搜索影片、年份、类型，或跳转到功能',
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (_text.text.isEmpty) ...[
                      for (final d in _destinations)
                        ListTile(
                          dense: true,
                          leading: Icon(d.$2, size: 18),
                          title: Text(
                            d.$3,
                            style: const TextStyle(fontSize: 13),
                          ),
                          trailing: const Icon(
                            Icons.subdirectory_arrow_left,
                            size: 16,
                          ),
                          onTap: () => Navigator.pop(context, d.$1),
                        ),
                      const Divider(height: 18),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                        child: Text(
                          '设置',
                          style: WowType.monoLabel(9, spacing: 1.4),
                        ),
                      ),
                      for (final c in widget.commands)
                        ListTile(
                          dense: true,
                          leading: Icon(c.icon, size: 18),
                          title: Text(
                            c.label,
                            style: const TextStyle(fontSize: 13),
                          ),
                          trailing: const Icon(Icons.tune, size: 15),
                          onTap: () => Navigator.pop(context, c),
                        ),
                    ] else ...[
                      for (final i in items)
                        ListTile(
                          leading: const Icon(Icons.movie_outlined, size: 18),
                          title: Text(
                            i.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                          subtitle: Text(
                            '${i.year ?? '年份未知'} · ${widget.store.sources.where((s) => s.id == i.sourceId).firstOrNull?.name ?? '未知来源'} · ${i.genres.join(' / ')}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onTap: () => Navigator.pop(context, i),
                        ),
                      ListTile(
                        leading: const Icon(Icons.search, size: 18),
                        title: const Text(
                          '在媒体库中查看全部结果',
                          style: TextStyle(fontSize: 13),
                        ),
                        onTap: () => Navigator.pop(context, _text.text),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Turn window drags into a sample stream. `onWindowMove` can fire faster than
/// `getPosition` resolves, so a read in flight suppresses the next one.
class _WindowShakeListener extends WindowListener {
  _WindowShakeListener(this.onSample);

  final void Function(double x, DateTime at) onSample;
  bool _reading = false;

  @override
  void onWindowMove() {
    if (_reading) return;
    _reading = true;
    _read();
  }

  Future<void> _read() async {
    try {
      final position = await windowManager.getPosition();
      onSample(position.dx, DateTime.now());
    } catch (error) {
      debugPrint('window shake sample failed: $error');
    } finally {
      _reading = false;
    }
  }
}
