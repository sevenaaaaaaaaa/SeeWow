import 'package:flutter/material.dart';

import '../data/library_store.dart';
import '../design/cinema_widgets.dart';
import '../design/liquid_glass.dart';
import '../design/tokens.dart';
import '../design/skin.dart';
import '../domain/catalog_category.dart';
import '../domain/collection_engine.dart';
import '../domain/media_item.dart';
import '../sources/online_feed.dart';
import '../sources/online_vod_service.dart';

class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.store,
    required this.onOpen,
    required this.onPlay,
    this.onAgent,
    this.onSources,
    this.onOnline,
    this.onlineSites = 0,
    this.onLibrary,
    this.onLongPull,
    this.onInteract,
    this.onSamples,
    this.feed,
    this.onOpenOnline,
  });
  final LibraryStore store;
  final ValueChanged<MediaItem> onOpen, onPlay;
  final ValueChanged<String>? onAgent;
  final VoidCallback? onSources, onLibrary;

  /// 打开「在线源」。`onlineSites` 是随包内置站点数，0 表示不显示这条入口。
  final VoidCallback? onOnline;
  final int onlineSites;
  final VoidCallback? onLongPull;

  /// Fired on any pointer-down: a shake right after a tap is never intended.
  final VoidCallback? onInteract;

  /// Loads the built-in public-domain starter library.
  final VoidCallback? onSamples;

  /// 在线源千人千面内容墙；null 表示不显示在线货架。
  final OnlineFeedController? feed;

  /// 点开在线条目：由壳层弹出作品详情（选线路后起播）。
  final void Function(OnlineSearchHit hit)? onOpenOnline;
  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final _prompt = TextEditingController();
  double _pull = 0;
  bool _spaceTriggered = false;

  // Shelves are rebuilt only when the library actually changes: the engine
  // walks every item, and the home feed rebuilds on every taste or progress
  // notification.
  List<AutoCollection> _shelves = const [];
  String _shelfSignature = '';

  List<AutoCollection> _autoShelves(LibraryStore store) {
    final items = store.items;
    final signature = '${store.revision}:${items.length}:${store.taste.genres.length}';
    if (signature == _shelfSignature) return _shelves;
    _shelfSignature = signature;
    _shelves = const CollectionEngine().build(items);
    return _shelves;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollEndNotification) {
      _pull = 0;
      _spaceTriggered = false;
      return false;
    }
    final metrics = notification.metrics;
    // Clamping physics keeps pixels at the top and reports negative
    // overscroll, while bouncing physics moves pixels below the minimum.
    if (notification is OverscrollNotification &&
        notification.overscroll < 0 &&
        metrics.extentBefore <= 0) {
      _pull += -notification.overscroll;
    } else if (metrics.pixels < metrics.minScrollExtent) {
      _pull = metrics.minScrollExtent - metrics.pixels;
    }
    if (!_spaceTriggered && _pull > 180) {
      _spaceTriggered = true;
      widget.onLongPull?.call();
    }
    return false;
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  void _send() {
    if (_prompt.text.trim().isNotEmpty) {
      widget.onAgent?.call(_prompt.text.trim());
    }
  }

  Widget _shelf(String title, String subtitle, List<MediaItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 30),
        SectionTitle(title, subtitle: subtitle),
        const SizedBox(height: 16),
        SizedBox(
          height: 310,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, n) => SizedBox(
              width: 160,
              child: FilmCard(
                item: items[n],
                store: widget.store,
                onOpen: () => widget.onOpen(items[n]),
                onPlay: () => widget.onPlay(items[n]),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 在线货架：与本地货架同一张海报尺寸，卡片右上角带「在线」角标。
  Widget _onlineShelf(
    BuildContext context,
    String title,
    String subtitle,
    List<OnlineSearchHit> hits,
  ) {
    final feed = widget.feed;
    if (hits.isEmpty || feed == null || widget.onOpenOnline == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 30),
        SectionTitle(
          title,
          subtitle: subtitle,
          action: TextButton(
            onPressed: () => feed.refresh(force: true),
            child: Text(feed.state == OnlineFeedState.loading ? '刷新中…' : '换一批 →'),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 310,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: hits.length,
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (_, n) => SizedBox(
              width: 160,
              child: OnlineFilmCard(
                hit: hits[n],
                onOpen: () => widget.onOpenOnline!(hits[n]),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.feed]),
    builder: (context, _) {
      final store = widget.store;
      final picks = store.recommendations(limit: 12);
      final onlineFeed = widget.feed?.feed;
      final featured =
          picks.firstOrNull?.item ??
          store.movies.firstOrNull ??
          store.items.firstOrNull;
      final recent = [...store.movies]
        ..sort(
          (a, b) => (b.addedAt ?? DateTime(1970)).compareTo(
            a.addedAt ?? DateTime(1970),
          ),
        );
      final documentaries = filterCategory(
        store.items,
        CatalogCategory.documentary,
      ).take(12).toList();
      final shortDramas = <MediaItem>[];
      final seenShows = <String>{};
      for (final item in filterCategory(
        store.items,
        CatalogCategory.shortDrama,
      )) {
        final key = item.showTitle ?? item.displayTitle;
        if (seenShows.add(key)) shortDramas.add(item);
        if (shortDramas.length >= 12) break;
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 700;
          final pad = compact ? 20.0 : 32.0;
          return Listener(
            onPointerDown: (_) => widget.onInteract?.call(),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(pad, 24, pad, 48),
                children: [
                  // 手势不写说明书：摇一摇与下拉照旧生效，但首页不再用一行教学
                  // 文字占掉首屏的注意力。口味入口留在同一个位置。
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => _preferences(context),
                      icon: const Icon(Icons.tune_rounded, size: 15),
                      label: const Text('调整我的口味'),
                    ),
                  ),
                  if (widget.onOnline != null && widget.onlineSites > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: _OnlineSourcesBand(
                        count: widget.onlineSites,
                        onTap: widget.onOnline!,
                      ),
                    ),
                  const SizedBox(height: 24),
                  if (featured == null)
                    CinemaPanel(
                      child: EmptyCinema(
                        icon: Icons.video_library_outlined,
                        title: '你的私人影院，从第一部开始',
                        description:
                            '连接本地文件夹、NAS 或网盘 WebDAV。影片会汇入同一个片库，推荐也从你的真实收藏开始。'
                            '还没有片源？先看几部免版权影片，不用登录、不用配置。',
                        action: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GlassButton(
                              label: '连接第一个片源',
                              icon: Icons.add_rounded,
                              prominent: true,
                              onTap: widget.onSources,
                            ),
                            if (widget.onSamples != null)
                              TextButton.icon(
                                onPressed: widget.onSamples,
                                icon: const Icon(Icons.public, size: 16),
                                label: const Text('载入免版权示例片库'),
                              ),
                          ],
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height:
                          (compact ? 380 : 360) +
                          (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(
                                0,
                                2,
                              ) *
                              240,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          WowSkin.I.spec.radius,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            FilmArtwork(item: featured, landscape: true),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  stops: [0, .55, 1],
                                  colors: [
                                    // 96% 不透明的遮罩等于把封面擦掉：左侧压到 78%
                                    // 保住标题可读，右侧彻底放开，让画面自己说话。
                                    Color(0xC8101314),
                                    Color(0x86101314),
                                    Color(0x00101314),
                                  ],
                                ),
                              ),
                            ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Color(0xDD101314),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: EdgeInsets.all(compact ? 24 : 32),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.auto_awesome_rounded,
                                        color: Colors.white70,
                                        size: 15,
                                      ),
                                      const SizedBox(width: 8),
                                      Eyebrow(
                                        'TONIGHT’S PICK',
                                        color: Colors.white70,
                                      ),
                                      const Spacer(),
                                      if (!compact)
                                        const Eyebrow('FROM YOUR LIBRARY'),
                                    ],
                                  ),
                                  const Spacer(),
                                  Text(
                                    featured.libraryTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 32 : 42,
                                      height: 1.12,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                      letterSpacing: -1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    [
                                      if (featured.year != null)
                                        '${featured.year}',
                                      ...featured.genres.take(2),
                                      if (featured.duration > 0)
                                        '${(featured.duration / 60).ceil()} 分钟',
                                      if (featured.quality.isNotEmpty)
                                        featured.quality,
                                    ].join('  ·  '),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFFCDCFCC),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 480,
                                    ),
                                    child: Text(
                                      featured.overview.isEmpty
                                          ? '从你的片库出发，发现下一部值得投入的电影。'
                                          : featured.overview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        height: 1.7,
                                        color: Color(0xFFC4C6C2),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      FilledButton.icon(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: Colors.white,
                                          foregroundColor: const Color(
                                            0xFF121318,
                                          ),
                                        ),
                                        onPressed: () =>
                                            widget.onPlay(featured),
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                        ),
                                        label: Text(
                                          featured.position > 30 &&
                                                  !featured.watched
                                              ? '继续播放'
                                              : '开始观看',
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(
                                            color: Colors.white38,
                                          ),
                                        ),
                                        onPressed: () =>
                                            store.toggleWatchlist(featured),
                                        icon: Icon(
                                          store.taste.watchlist.contains(
                                                featured.id,
                                              )
                                              ? Icons.check
                                              : Icons.add,
                                          size: 18,
                                        ),
                                        label: Text(
                                          store.taste.watchlist.contains(
                                                featured.id,
                                              )
                                              ? '已加入待看'
                                              : '加入待看',
                                        ),
                                      ),
                                      IconButton(
                                        onPressed: () =>
                                            widget.onOpen(featured),
                                        tooltip: '影片详情',
                                        icon: const Icon(
                                          Icons.info_outline,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 18),
                  CinemaPanel(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: WowColors.accent.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.auto_awesome,
                                color: WowColors.accent,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: _prompt,
                                onSubmitted: (_) => _send(),
                                decoration: const InputDecoration(
                                  hintText: '今晚想看什么？也可以让我整理片库…',
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                            IconButton.filled(
                              onPressed: _send,
                              tooltip: '交给 Agent',
                              icon: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            // 三个并列的按钮在首屏等于没有主次。片库体检这类
                            // 低频动作交给 Agent 自己说，首页只留两个最常见的开口。
                            for (final prompt in [
                              '按我的口味生成片单',
                              '找一部轻松的电影',
                            ])
                              ActionChip(
                                label: Text(
                                  prompt,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onPressed: () => widget.onAgent?.call(prompt),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (store.continueWatching.isNotEmpty) ...[
                    const SizedBox(height: 30),
                    SectionTitle(
                      '继续你的故事',
                      subtitle: '回到上次停下的地方',
                      action: TextButton(
                        onPressed: widget.onLibrary,
                        child: const Text('查看片库 →'),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height:
                          164 +
                          (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(
                                0,
                                2,
                              ) *
                              70,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: store.continueWatching.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (_, n) {
                          final i = store.continueWatching[n];
                          return SizedBox(
                            width: 244,
                            child: Material(
                              color: WowColors.panel,
                              borderRadius: BorderRadius.circular(
                                WowSkin.I.spec.posterRadius,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => widget.onPlay(i),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      height: 110,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          FilmArtwork(item: i, landscape: true),
                                          const Center(
                                            child: Icon(
                                              Icons.play_circle_fill_rounded,
                                              size: 34,
                                              color: Colors.white,
                                            ),
                                          ),
                                          Positioned(
                                            bottom: 0,
                                            left: 0,
                                            right: 0,
                                            child: LinearProgressIndicator(
                                              value: i.progress,
                                              minHeight: 3,
                                              color: WowColors.accent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        8,
                                        12,
                                        0,
                                      ),
                                      child: Text(
                                        i.displayTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        left: 12,
                                        top: 3,
                                      ),
                                      child: Text(
                                        i.duration > 0
                                            ? '剩余 ${(i.remainingSeconds / 60).ceil()} 分钟'
                                            : '继续播放',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: WowColors.muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  if (recent.isNotEmpty)
                    _shelf('最近加入', '刚入库的影片 · 摇一摇可刷新', recent.take(12).toList()),
                  if (documentaries.isNotEmpty)
                    _shelf('纪录片', '纪实、自然与人文片单', documentaries),
                  if (shortDramas.isNotEmpty)
                    _shelf('短剧', '单集 20 分钟内 · 竖屏短剧优先', shortDramas),
                  if (onlineFeed != null && onlineFeed.picks.isNotEmpty)
                    _onlineShelf(
                      context,
                      '在线为你放映',
                      '按「${onlineFeed.keywords.join(' / ')}」'
                      '从 ${onlineFeed.siteCount} 个采集站挑的 · 本机排序，不外发浏览数据',
                      onlineFeed.picks,
                    ),
                  if (onlineFeed != null && onlineFeed.dramaPicks.isNotEmpty)
                    _onlineShelf(
                      context,
                      '在线短剧',
                      '采集站短剧分类 · 与综合货架去重',
                      onlineFeed.dramaPicks,
                    ),
                  for (final shelf in _autoShelves(store))
                    _shelf(shelf.title, shelf.subtitle, shelf.items),
                  const SizedBox(height: 30),
                  SectionTitle(
                    '为你，再多一点发现',
                    subtitle: store.taste.genres.isEmpty
                        ? '根据喜欢与观看记录在本地排序 · 可在「调整我的口味」设置偏好'
                        : '偏爱 ${store.taste.genres.join(' / ')} · 不感兴趣的影片会退出推荐',
                  ),
                  const SizedBox(height: 18),
                  if (picks.isEmpty)
                    const CinemaPanel(
                      child: Text('暂无未看推荐。添加更多影片，或在媒体库恢复不感兴趣的条目。'),
                    )
                  else
                    SizedBox(
                      height: 310,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: picks.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 16),
                        itemBuilder: (_, n) => SizedBox(
                          width: 160,
                          child: FilmCard(
                            item: picks[n].item,
                            store: store,
                            reason: picks[n].reason,
                            onOpen: () => widget.onOpen(picks[n].item),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
  Future<void> _preferences(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('你的电影口味'),
      content: SizedBox(
        width: 430,
        child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '选择你喜欢的类型。喜欢、已看和不感兴趣也会影响之后的推荐。',
                style: WowType.body(13, color: WowColors.muted),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in {
                    '科幻',
                    '剧情',
                    '悬疑',
                    '喜剧',
                    '冒险',
                    '动画',
                    '爱情',
                    '纪录片',
                    '惊悚',
                    ...widget.store.items.expand((i) => i.genres),
                  })
                    FilterChip(
                      label: Text(g),
                      selected: widget.store.taste.genres.contains(g),
                      onSelected: (_) => widget.store.toggleGenre(g),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '已屏蔽 ${widget.store.taste.dislikedIds.length} 部影片。可从媒体库卡片菜单恢复。',
                style: WowType.body(12, color: WowColors.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    ),
  );
}

/// 首页顶部的「在线采集站」直达条。
///
/// 内置源包随包发之后，入口原本只挂在底部第五席的「更多」弹层里，用户点两次
/// 才挖得到，界面看上去和一个空应用没有区别。这条把它摆到首屏。
class _OnlineSourcesBand extends StatelessWidget {  const _OnlineSourcesBand({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: WowColors.panel,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: WowColors.accent.withValues(alpha: 0.14),
              ),
              child: Icon(
                Icons.travel_explore_rounded,
                size: 19,
                color: WowColors.accent,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '在线采集站',
                    style: WowType.body(14, color: WowColors.text),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '内置 $count 个直连站点 · 搜片名直接播，不用先配地址',
                    style: TextStyle(fontSize: 11, color: WowColors.muted),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: WowColors.muted,
            ),
          ],
        ),
      ),
    ),
  );
}

/// 在线条目的海报卡：与本地 FilmCard 同占位（160 宽、310 高货架），
/// 让在线内容混排进首页电视墙时不换气质。封面走采集站 URL，失败回退图标。
class OnlineFilmCard extends StatelessWidget {
  const OnlineFilmCard({super.key, required this.hit, required this.onOpen});

  final OnlineSearchHit hit;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final item = hit.item;
    return Material(
      color: WowColors.panel,
      borderRadius: BorderRadius.circular(WowSkin.I.spec.posterRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.pic.isNotEmpty)
                    Image.network(
                      item.pic,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFF101314),
                        child: Center(
                          child: Icon(
                            Icons.movie_outlined,
                            size: 30,
                            color: Colors.white24,
                          ),
                        ),
                      ),
                    )
                  else
                    const ColoredBox(
                      color: Color(0xFF101314),
                      child: Center(
                        child: Icon(
                          Icons.movie_outlined,
                          size: 30,
                          color: Colors.white24,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        '在线',
                        style: TextStyle(fontSize: 9, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 0),
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 3, 8, 6),
              child: Text(
                [
                  if (item.year.isNotEmpty) item.year,
                  if (hit.category.isNotEmpty) hit.category,
                  hit.site.name,
                ].take(3).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: WowColors.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
