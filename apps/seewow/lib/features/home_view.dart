import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../data/library_store.dart';
import '../design/cinema_widgets.dart';
import '../design/desktop_input.dart';
import '../design/liquid_glass.dart';
import '../design/render_performance.dart';
import '../design/skin.dart';
import '../design/tokens.dart';
import '../design/waterfall.dart';
import '../domain/library_intelligence.dart';
import '../domain/media_item.dart';
import '../sources/online_catalog.dart';
import '../sources/online_feed.dart';
import '../sources/online_vod_service.dart';
import '../sources/work_aggregator.dart';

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

  /// 打开「在线」。`onlineSites` 是随包内置站点数，0 表示不显示这条入口。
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

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollEndNotification) {
      _pull = 0;
      _spaceTriggered = false;
      return false;
    }
    final metrics = notification.metrics;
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

  void _openTopic(OnlineTopicShelf shelf) {
    Navigator.of(context).push(
      GlassPageRoute<void>(
        builder: (_) => _TopicDetailView(
          shelf: shelf,
          siteCounts: widget.feed?.feed?.siteCounts ?? const {},
          onOpenOnline: (hit) => widget.onOpenOnline?.call(hit),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.feed]),
    builder: (context, _) {
      final store = widget.store;
      final picks = store.recommendations(limit: 24);
      final onlineFeed = widget.feed?.feed;
      final isOnlineLoading = widget.feed?.state == OnlineFeedState.loading;
      final featuredLocal =
          picks.firstOrNull?.item ??
          store.movies.firstOrNull ??
          store.items.firstOrNull;

      // 首推轮播数据：在线首推优先登场，本地推荐（如有）并入焦点池，最多 5 张。
      final heroSlides = <_HeroSlide>[
        if (onlineFeed != null && onlineFeed.heroPicks.isNotEmpty)
          _HeroSlide.online(
            onlineFeed.heroPicks.first,
            siteCount: onlineFeed.sitesFor(onlineFeed.heroPicks.first),
          ),
        if (featuredLocal != null) _HeroSlide.local(featuredLocal),
        if (onlineFeed != null)
          for (final hit in onlineFeed.heroPicks.skip(1).take(4))
            _HeroSlide.online(hit, siteCount: onlineFeed.sitesFor(hit)),
      ].take(5).toList(growable: false);

      final hotPicks = onlineFeed?.hotPicks ?? const <OnlineSearchHit>[];
      final topics = onlineFeed?.topics ?? const <OnlineTopicShelf>[];
      final libraryTitles = {
        for (final item in store.items)
          WorkAggregator.normalizeTitle(item.showTitle ?? item.title),
      }..removeWhere((name) => name.isEmpty);

      // 为你推荐货架：本地推荐 + 在线个性化推荐混排，取前 16 部做横向精选。
      final recommendedRail = mixWall(
        picks,
        onlineFeed?.picks ?? const <OnlineSearchHit>[],
        libraryTitles: libraryTitles,
        limit: 16,
      );

      // 探索片墙：完整混排瀑布流。
      final wall = mixWall(
        picks,
        [...?onlineFeed?.picks, ...?onlineFeed?.dramaPicks],
        libraryTitles: libraryTitles,
      );
      final keywords = onlineFeed?.keywords;
      final filtered =
          widget.feed?.filteredOnline() ?? const <OnlineSearchHit>[];
      final textScaleExtra = (MediaQuery.textScalerOf(context).scale(1) - 1)
          .clamp(0.0, 2.0);

      return LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 700;
          final pad = compact ? 18.0 : 32.0;
          final wallColumns = ((constraints.maxWidth - pad * 2) / 168)
              .floor()
              .clamp(2, 8);
          return Listener(
            onPointerDown: (_) => widget.onInteract?.call(),
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 20, pad, 0),
                    sliver: SliverList.list(
                      children: [
                        // ── 1. 首推焦点轮播 ──────────────────────────────────
                        if (heroSlides.isNotEmpty)
                          RepaintBoundary(
                            child: _HeroSpotlight(
                              slides: heroSlides,
                              compact: compact,
                              store: store,
                              onPlayLocal: widget.onPlay,
                              onOpenLocal: widget.onOpen,
                              onOpenOnline: (hit) =>
                                  widget.onOpenOnline?.call(hit),
                              onOnline: widget.onOnline,
                            ),
                          )
                        else if (isOnlineLoading)
                          _HeroLoadingPlaceholder(compact: compact)
                        else
                          CinemaPanel(
                            child: EmptyCinema(
                              icon: Icons.video_library_outlined,
                              title: '你的私人影院，从第一部开始',
                              description:
                                  '连接本地文件夹、NAS 或网盘 WebDAV，或直接浏览内置在线源。'
                                  '影片会汇入同一个片库，推荐也从你的真实收藏开始。',
                              action: Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  GlassButton(
                                    label: '连接第一个片源',
                                    icon: Icons.add_rounded,
                                    prominent: true,
                                    onTap: widget.onSources,
                                  ),
                                  if (widget.onOnline != null &&
                                      widget.onlineSites > 0)
                                    GlassButton(
                                      label: '去在线源找片',
                                      icon: Icons.travel_explore_rounded,
                                      onTap: widget.onOnline,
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
                          ),

                        // ── 2. 继续你的故事 ──────────────────────────────────
                        if (store.continueWatching.isNotEmpty) ...[
                          const SizedBox(height: 28),
                          SectionTitle(
                            '继续你的故事',
                            subtitle: '回到上次停下的地方',
                            action: TextButton(
                              onPressed: widget.onLibrary,
                              child: const Text('查看片库 →'),
                            ),
                          ),
                          const SizedBox(height: 14),
                          RepaintBoundary(
                            child: SizedBox(
                              height: 166 + textScaleExtra * 70,
                              child: WheelToHorizontal(
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: store.continueWatching.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 14),
                                  itemBuilder: (_, n) => _ContinueCard(
                                    item: store.continueWatching[n],
                                    onPlay: () =>
                                        widget.onPlay(store.continueWatching[n]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],

                        // ── 3. 最近热播 ─────────────────────────────────────
                        if (hotPicks.isNotEmpty ||
                            (isOnlineLoading && widget.feed != null)) ...[
                          const SizedBox(height: 30),
                          SectionTitle(
                            '最近热播',
                            subtitle: hotPicks.isEmpty
                                ? '正在同步各站最新更新…'
                                : '跨站同步更新 · 按多站热度与更新时间排序',
                            action: widget.feed == null
                                ? null
                                : TextButton(
                                    onPressed: () {
                                      widget.feed!.setFilter(
                                        const OnlineWallFilter.latest(),
                                      );
                                    },
                                    child: const Text('更多最新 →'),
                                  ),
                          ),
                          const SizedBox(height: 14),
                          if (hotPicks.isEmpty)
                            _RailSkeleton(compact: compact)
                          else
                            RepaintBoundary(
                              child: SizedBox(
                                height:
                                    (compact ? 252 : 276) +
                                    textScaleExtra * 72,
                                child: WheelToHorizontal(
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: hotPicks.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 12),
                                    itemBuilder: (_, n) {
                                      final hit = hotPicks[n];
                                      return SizedBox(
                                        width: compact ? 138 : 154,
                                        child: OnlineFilmCard(
                                          hit: hit,
                                          rank: n + 1,
                                          siteCount:
                                              onlineFeed?.sitesFor(hit) ?? 1,
                                          onOpen: () =>
                                              widget.onOpenOnline?.call(hit),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                        ],

                        // ── 4. 为你推荐 ─────────────────────────────────────
                        if (recommendedRail.isNotEmpty ||
                            (isOnlineLoading && widget.feed != null)) ...[
                          const SizedBox(height: 30),
                          SectionTitle(
                            '为你推荐',
                            subtitle: keywords == null || keywords.isEmpty
                                ? '综合你的观影口味、收藏与片库偏好 · 本机排序'
                                : '按「${keywords.join(' / ')}」等偏好混排 · 本机排序不外发数据',
                            action: TextButton.icon(
                              onPressed: () => _preferences(context),
                              icon: const Icon(Icons.tune_rounded, size: 15),
                              label: const Text('调整口味'),
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (recommendedRail.isEmpty)
                            _RailSkeleton(compact: compact)
                          else
                            RepaintBoundary(
                              child: SizedBox(
                                height:
                                    (compact ? 258 : 284) +
                                    textScaleExtra * 76,
                                child: WheelToHorizontal(
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: recommendedRail.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 12),
                                    itemBuilder: (_, n) {
                                      final entry = recommendedRail[n];
                                      return SizedBox(
                                        width: compact ? 138 : 154,
                                        child: entry.isOnline
                                            ? OnlineFilmCard(
                                                hit: entry.online!,
                                                siteCount:
                                                    onlineFeed?.sitesFor(
                                                      entry.online!,
                                                    ) ??
                                                    1,
                                                reason: _onlineReason(
                                                  entry.online!,
                                                  keywords,
                                                ),
                                                onOpen: () => widget
                                                    .onOpenOnline
                                                    ?.call(entry.online!),
                                              )
                                            : FilmCard(
                                                item: entry.local!,
                                                store: store,
                                                reason: picks
                                                    .firstWhere(
                                                      (pick) =>
                                                          pick.item.id ==
                                                          entry.local!.id,
                                                      orElse: () => FilmPick(
                                                        entry.local!,
                                                        0,
                                                        '',
                                                      ),
                                                    )
                                                    .reason,
                                                onOpen: () =>
                                                    widget.onOpen(entry.local!),
                                                onPlay: () =>
                                                    widget.onPlay(entry.local!),
                                              ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                        ],

                        // ── 5. 精选专题 ─────────────────────────────────────
                        if (topics.isNotEmpty) ...[
                          const SizedBox(height: 30),
                          const SectionTitle(
                            '精选专题',
                            subtitle: '按题材与风格策展的在线合集 · 点击查看整组片单',
                          ),
                          const SizedBox(height: 14),
                          RepaintBoundary(
                            child: SizedBox(
                              height:
                                  (compact ? 148 : 160) + textScaleExtra * 62,
                              child: WheelToHorizontal(
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: topics.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 14),
                                  itemBuilder: (_, n) => _TopicCard(
                                    shelf: topics[n],
                                    compact: compact,
                                    onTap: () => _openTopic(topics[n]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],

                        // ── 6. 影院助手快捷入口 ───────────────────────────────
                        const SizedBox(height: 28),
                        CinemaPanel(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: WowColors.accent.withValues(
                                        alpha: .12,
                                      ),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      Icons.auto_awesome,
                                      color: WowColors.accent,
                                      size: 17,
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
                                    tooltip: '交给助手',
                                    icon: const Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 18,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final prompt in [
                                    '按我的口味生成片单',
                                    '找一部轻松的电影',
                                  ])
                                    ActionChip(
                                      label: Text(
                                        prompt,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      onPressed: () =>
                                          widget.onAgent?.call(prompt),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        // ── 7. 探索片墙标题与筛选 ─────────────────────────────
                        const SizedBox(height: 30),
                        SectionTitle(
                          '探索片墙',
                          subtitle: onlineFeed == null
                              ? '本地片库与在线资源的完整片墙'
                              : '已聚合 ${onlineFeed.siteCount} 个在线源 · 共 ${widget.feed?.catalogCount ?? 0} 部可播资源',
                          action: Wrap(
                            spacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (widget.onOnline != null &&
                                  widget.onlineSites > 0)
                                TextButton(
                                  onPressed: widget.onOnline,
                                  child: const Text('搜全网'),
                                ),
                              if (widget.feed != null)
                                TextButton(
                                  onPressed: () =>
                                      widget.feed!.refresh(force: true),
                                  child: Text(
                                    isOnlineLoading ? '刷新中…' : '换一批 →',
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (widget.feed != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: OnlineFilterChips(controller: widget.feed!),
                          ),
                      ],
                    ),
                  ),

                  // ── 7b. 懒加载探索片墙（仅构建视口内可见海报卡，大幅降低首帧与滚动开销）──
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(pad, 0, pad, 56),
                    sliver: filtered.isNotEmpty
                        ? SliverGrid.builder(
                            itemCount: filtered.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: wallColumns,
                                  crossAxisSpacing: 14,
                                  mainAxisSpacing: 14,
                                  childAspectRatio: kWallCellAspect,
                                ),
                            itemBuilder: (context, n) => RepaintBoundary(
                              child: OnlineFilmCard(
                                hit: filtered[n],
                                siteCount:
                                    onlineFeed?.sitesFor(filtered[n]) ?? 1,
                                onOpen: () =>
                                    widget.onOpenOnline?.call(filtered[n]),
                              ),
                            ),
                          )
                        : widget.feed != null && !widget.feed!.filter.isAll
                        ? SliverToBoxAdapter(
                            child: CinemaPanel(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '这个筛选下暂时没有在线内容，换个分类或点「换一批」试试。',
                                      style: WowType.body(
                                        13,
                                        color: WowColors.muted,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => widget.feed!.setFilter(
                                      const OnlineWallFilter.all(),
                                    ),
                                    child: const Text('回到全部'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : wall.isEmpty && isOnlineLoading
                        ? SliverToBoxAdapter(
                            child: _RailSkeleton(compact: compact),
                          )
                        : wall.isEmpty
                        ? const SliverToBoxAdapter(
                            child: CinemaPanel(
                              child: Text(
                                '暂无未看推荐。添加更多影片、连接在线源，或在媒体库恢复不感兴趣的条目。',
                              ),
                            ),
                          )
                        : SliverGrid.builder(
                            itemCount: wall.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: wallColumns,
                                  crossAxisSpacing: 14,
                                  mainAxisSpacing: 14,
                                  childAspectRatio: kWallCellAspect,
                                ),
                            itemBuilder: (context, n) {
                              final entry = wall[n];
                              return RepaintBoundary(
                                child: entry.isOnline
                                    ? OnlineFilmCard(
                                        hit: entry.online!,
                                        siteCount:
                                            onlineFeed?.sitesFor(
                                              entry.online!,
                                            ) ??
                                            1,
                                        onOpen: () => widget.onOpenOnline?.call(
                                          entry.online!,
                                        ),
                                      )
                                    : FilmCard(
                                        item: entry.local!,
                                        store: store,
                                        reason: picks
                                            .firstWhere(
                                              (pick) =>
                                                  pick.item.id ==
                                                  entry.local!.id,
                                              orElse: () => FilmPick(
                                                entry.local!,
                                                0,
                                                '',
                                              ),
                                            )
                                            .reason,
                                        onOpen: () =>
                                            widget.onOpen(entry.local!),
                                        onPlay: () =>
                                            widget.onPlay(entry.local!),
                                      ),
                              );
                            },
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

  String? _onlineReason(OnlineSearchHit hit, List<String>? keywords) {
    if (keywords != null) {
      for (final word in keywords) {
        if (hit.category.contains(word) || hit.item.name.contains(word)) {
          return '契合「$word」口味';
        }
      }
    }
    final score = double.tryParse(hit.item.score) ?? 0;
    if (score >= 7.5) return '高分口碑 ★ ${hit.item.score}';
    if (hit.item.remarks.isNotEmpty) return hit.item.remarks;
    return null;
  }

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

/// 首推轮播的一张焦点卡：支持本地影片与在线热播混排。
class _HeroSlide {
  const _HeroSlide.local(MediaItem this.local)
      : online = null,
        siteCount = 1;
  const _HeroSlide.online(OnlineSearchHit this.online, {this.siteCount = 1})
      : local = null;

  final MediaItem? local;
  final OnlineSearchHit? online;
  final int siteCount;

  bool get isOnline => online != null;
}

/// 首页首推轮播组件：支持多张焦点切换、宽屏浮雕海报构图与手机全幅海报构图。
class _HeroSpotlight extends StatefulWidget {
  const _HeroSpotlight({
    required this.slides,
    required this.compact,
    required this.store,
    required this.onPlayLocal,
    required this.onOpenLocal,
    required this.onOpenOnline,
    this.onOnline,
  });

  final List<_HeroSlide> slides;
  final bool compact;
  final LibraryStore store;
  final ValueChanged<MediaItem> onPlayLocal;
  final ValueChanged<MediaItem> onOpenLocal;
  final ValueChanged<OnlineSearchHit> onOpenOnline;
  final VoidCallback? onOnline;

  @override
  State<_HeroSpotlight> createState() => _HeroSpotlightState();
}

class _HeroSpotlightState extends State<_HeroSpotlight> {
  final PageController _controller = PageController();
  int _page = 0;

  @override
  void didUpdateWidget(_HeroSpotlight old) {
    super.didUpdateWidget(old);
    if (_page >= widget.slides.length && widget.slides.isNotEmpty) {
      _page = 0;
      if (_controller.hasClients) _controller.jumpToPage(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    if (index < 0 || index >= widget.slides.length) return;
    if (_controller.hasClients) {
      _controller.animateToPage(
        index,
        duration: const Duration(milliseconds: 360),
        curve: WowMotion.page,
      );
    }
    setState(() => _page = index);
  }

  @override
  Widget build(BuildContext context) {
    final textExtra =
        (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0.0, 2.0);
    final height = (widget.compact ? 372.0 : 368.0) + textExtra * 240.0;

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(WowSkin.I.spec.radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: widget.slides.length,
              onPageChanged: (index) => setState(() => _page = index),
              itemBuilder: (context, index) {
                final slide = widget.slides[index];
                return slide.isOnline
                    ? _OnlineHeroCard(
                        hit: slide.online!,
                        siteCount: slide.siteCount,
                        compact: widget.compact,
                        onOpen: () => widget.onOpenOnline(slide.online!),
                        onOnline: widget.onOnline,
                      )
                    : _LocalHeroCard(
                        item: slide.local!,
                        compact: widget.compact,
                        store: widget.store,
                        onPlay: () => widget.onPlayLocal(slide.local!),
                        onOpen: () => widget.onOpenLocal(slide.local!),
                      );
              },
            ),
            if (widget.slides.length > 1)
              Positioned(
                right: widget.compact ? 18 : 28,
                bottom: widget.compact ? 16 : 22,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!widget.compact) ...[
                      _HeroArrowButton(
                        icon: Icons.chevron_left_rounded,
                        tooltip: '上一条首推',
                        onTap: () => _goTo(
                          (_page - 1 + widget.slides.length) %
                              widget.slides.length,
                        ),
                      ),
                      const SizedBox(width: 6),
                      _HeroArrowButton(
                        icon: Icons.chevron_right_rounded,
                        tooltip: '下一条首推',
                        onTap: () => _goTo((_page + 1) % widget.slides.length),
                      ),
                      const SizedBox(width: 12),
                    ],
                    for (var i = 0; i < widget.slides.length; i++)
                      GestureDetector(
                        onTap: () => _goTo(i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          margin: const EdgeInsets.only(left: 5),
                          width: i == _page ? 20 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(99),
                            color: i == _page
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.36),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HeroArrowButton extends StatelessWidget {
  const _HeroArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: Colors.black.withValues(alpha: 0.42),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 18, color: Colors.white),
        ),
      ),
    ),
  );
}

class _OnlineHeroCard extends StatelessWidget {
  const _OnlineHeroCard({
    required this.hit,
    required this.siteCount,
    required this.compact,
    required this.onOpen,
    this.onOnline,
  });

  final OnlineSearchHit hit;
  final int siteCount;
  final bool compact;
  final VoidCallback onOpen;
  final VoidCallback? onOnline;

  @override
  Widget build(BuildContext context) {
    final item = hit.item;
    final synopsis = item.cleanSynopsis;
    final metaParts = [
      if (item.year.isNotEmpty) item.year,
      if (item.area.isNotEmpty) item.area,
      if (hit.category.isNotEmpty) hit.category,
      if (item.remarks.isNotEmpty) item.remarks,
      if (item.score.isNotEmpty) '★ ${item.score}',
    ];
    final description = synopsis.isNotEmpty
        ? synopsis
        : item.actor.isNotEmpty
        ? '主演：${item.actor}'
        : '来自「${hit.site.name}」的在线精选，点击即可择优线路直接播放。';

    return Stack(
      fit: StackFit.expand,
      children: [
        // 底层背景：流畅模式跳过离屏高斯模糊，直接用小尺寸低采样氛围图 + 暗遮罩；
        // 完整模式也把底图解码宽度压到 160px 再模糊，GPU 片段采样量下降百倍。
        if (item.pic.isNotEmpty)
          compact
              ? Image.network(
                  item.pic,
                  fit: BoxFit.cover,
                  cacheWidth: 480,
                  filterQuality: RenderPerformance.liteVisuals
                      ? FilterQuality.low
                      : FilterQuality.medium,
                  alignment: const Alignment(0, -0.25),
                  errorBuilder: (_, _, _) => const _HeroBackdropFallback(),
                )
              : RenderPerformance.liteVisuals
              ? Opacity(
                  opacity: 0.42,
                  child: Image.network(
                    item.pic,
                    fit: BoxFit.cover,
                    cacheWidth: 120,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, _, _) => const _HeroBackdropFallback(),
                  ),
                )
              : RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                    child: Transform.scale(
                      scale: 1.08,
                      child: Image.network(
                        item.pic,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        filterQuality: FilterQuality.low,
                        errorBuilder: (_, _, _) =>
                            const _HeroBackdropFallback(),
                      ),
                    ),
                  ),
                )
        else
          const _HeroBackdropFallback(),

        // 深色影院遮罩：保证不论深色/浅色皮肤，白字在首推卡上始终清晰易读。
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: [0, 0.58, 1],
              colors: [
                Color(0xDE0E1116),
                Color(0xA60E1116),
                Color(0x520E1116),
              ],
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              stops: [0, 0.52, 1],
              colors: [
                Color(0xE80E1116),
                Color(0x400E1116),
                Colors.transparent,
              ],
            ),
          ),
        ),

        Padding(
          padding: EdgeInsets.all(compact ? 22 : 30),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: WowColors.accent.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.local_fire_department_rounded,
                                size: 12,
                                color: WowColors.onAccent,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '今日首推',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: WowColors.onAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (siteCount >= 2)
                          _HeroGlassTag('$siteCount 站热播')
                        else
                          _HeroGlassTag(hit.site.name),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 28 : 38,
                        height: 1.12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -1.0,
                      ),
                    ),
                    if (metaParts.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        metaParts.take(4).join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFD5D8DD),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 500),
                      child: Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.6,
                          color: Color(0xFFC5C9D0),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF121318),
                          ),
                          onPressed: onOpen,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('立即观看'),
                        ),
                        if (!compact && onOnline != null)
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white38),
                            ),
                            onPressed: onOnline,
                            icon: const Icon(
                              Icons.travel_explore_rounded,
                              size: 16,
                            ),
                            label: const Text('全网搜片'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              // 宽屏右侧展示清晰的 2:3 原始竖版海报，避免强行拉横裁剪人脸。
              if (!compact && item.pic.isNotEmpty) ...[
                const SizedBox(width: 28),
                Center(
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 24,
                            offset: const Offset(0, 12),
                          ),
                        ],
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.network(
                        item.pic,
                        fit: BoxFit.cover,
                        cacheWidth: 420,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroGlassTag extends StatelessWidget {
  const _HeroGlassTag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 10.5,
        color: Colors.white,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}

class _HeroBackdropFallback extends StatelessWidget {
  const _HeroBackdropFallback();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            WowColors.accent.withValues(alpha: 0.25),
            const Color(0xFF151922),
          ),
          const Color(0xFF0E1116),
        ],
      ),
    ),
  );
}

class _LocalHeroCard extends StatelessWidget {
  const _LocalHeroCard({
    required this.item,
    required this.compact,
    required this.store,
    required this.onPlay,
    required this.onOpen,
  });

  final MediaItem item;
  final bool compact;
  final LibraryStore store;
  final VoidCallback onPlay;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      FilmArtwork(item: item, landscape: true),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            stops: [0, 0.55, 1],
            colors: [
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
            colors: [Color(0xDD101314), Colors.transparent],
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.all(compact ? 22 : 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  color: Colors.white70,
                  size: 15,
                ),
                const SizedBox(width: 8),
                const Eyebrow('TONIGHT’S PICK', color: Colors.white70),
                const Spacer(),
                if (!compact)
                  const Eyebrow('FROM YOUR LIBRARY', color: Colors.white60),
              ],
            ),
            const Spacer(),
            Text(
              item.libraryTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 30 : 40,
                height: 1.12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                letterSpacing: -1.2,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              [
                if (item.year != null) '${item.year}',
                ...item.genres.take(2),
                if (item.duration > 0) '${(item.duration / 60).ceil()} 分钟',
                if (item.quality.isNotEmpty) item.quality,
              ].join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFFCDCFCC)),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Text(
                item.overview.isEmpty
                    ? '从你的片库出发，发现下一部值得投入的电影。'
                    : item.overview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.65,
                  color: Color(0xFFC4C6C2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF121318),
                  ),
                  onPressed: onPlay,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    item.position > 30 && !item.watched ? '继续播放' : '开始观看',
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  onPressed: () => store.toggleWatchlist(item),
                  icon: Icon(
                    store.taste.watchlist.contains(item.id)
                        ? Icons.check
                        : Icons.add,
                    size: 18,
                  ),
                  label: Text(
                    store.taste.watchlist.contains(item.id) ? '已加入待看' : '加入待看',
                  ),
                ),
                IconButton(
                  onPressed: onOpen,
                  tooltip: '影片详情',
                  icon: const Icon(Icons.info_outline, color: Colors.white),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}

class _HeroLoadingPlaceholder extends StatelessWidget {
  const _HeroLoadingPlaceholder({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    height: compact ? 300 : 320,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(WowSkin.I.spec.radius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.alphaBlend(
            WowColors.accent.withValues(alpha: 0.14),
            WowColors.panel,
          ),
          WowColors.panel,
        ],
      ),
      border: Border.all(color: WowColors.line),
    ),
    padding: EdgeInsets.all(compact ? 22 : 30),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Eyebrow('SYNCING ONLINE CINEMA'),
        const Spacer(),
        Text(
          '正在同步首推与最近热播…',
          style: WowType.display(compact ? 24 : 30, FontWeight.w600),
        ),
        const SizedBox(height: 10),
        Text(
          '正在从内置在线站点整理今日首推、最近热播与精选专题，稍候即现。',
          style: WowType.body(12.5, color: WowColors.muted),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            width: 180,
            child: LinearProgressIndicator(
              minHeight: 3,
              color: WowColors.accent,
              backgroundColor: WowColors.wash(0.12),
            ),
          ),
        ),
      ],
    ),
  );
}

class _RailSkeleton extends StatelessWidget {
  const _RailSkeleton({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: compact ? 228 : 248,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 6,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (_, _) => SizedBox(
        width: compact ? 138 : 154,
        child: Container(
          decoration: BoxDecoration(
            color: WowColors.panel,
            borderRadius: BorderRadius.circular(WowSkin.I.spec.posterRadius),
            border: Border.all(color: WowColors.line.withValues(alpha: 0.5)),
          ),
        ),
      ),
    ),
  );
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.item, required this.onPlay});
  final MediaItem item;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 244,
    child: Material(
      color: WowColors.panel,
      borderRadius: BorderRadius.circular(WowSkin.I.spec.posterRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPlay,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 110,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FilmArtwork(item: item, landscape: true),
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
                      value: item.progress,
                      minHeight: 3,
                      color: WowColors.accent,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Text(
                item.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 3),
              child: Text(
                item.duration > 0
                    ? '剩余 ${(item.remainingSeconds / 60).ceil()} 分钟'
                    : '继续播放',
                style: TextStyle(fontSize: 10, color: WowColors.muted),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 首页「精选专题」可视化卡片：左侧专题标题与副标题，右侧双海报扇形叠层。
class _TopicCard extends StatelessWidget {
  const _TopicCard({
    required this.shelf,
    required this.compact,
    required this.onTap,
  });

  final OnlineTopicShelf shelf;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final topic = shelf.topic;
    final accent = Color(topic.accentValue);
    final isLight = WowColors.isLight;
    final posters = shelf.hits
        .where((h) => h.item.pic.isNotEmpty)
        .take(2)
        .toList(growable: false);
    final previewNames = shelf.hits
        .take(2)
        .map((h) => h.item.name)
        .join(' · ');

    return SizedBox(
      width: compact ? 256 : 292,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(WowSkin.I.spec.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(WowSkin.I.spec.radius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    accent.withValues(alpha: isLight ? 0.16 : 0.28),
                    WowColors.panel,
                  ),
                  WowColors.panel,
                ],
              ),
              border: Border.all(
                color: accent.withValues(alpha: isLight ? 0.28 : 0.26),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(
                              alpha: isLight ? 0.18 : 0.24,
                            ),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '${topic.badge} · ${shelf.hits.length} 部',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: isLight ? WowColors.text : Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          topic.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: WowColors.text,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (topic.subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            topic.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: WowColors.muted,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (previewNames.isNotEmpty)
                          Text(
                            previewNames,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: WowColors.fade(0.55),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (posters.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 82,
                      height: 112,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (posters.length > 1)
                            Positioned(
                              right: 0,
                              top: 6,
                              child: Transform.rotate(
                                angle: 0.09,
                                child: _MiniPoster(url: posters[1].item.pic),
                              ),
                            ),
                          Positioned(
                            left: 0,
                            top: 2,
                            child: Transform.rotate(
                              angle: -0.05,
                              child: _MiniPoster(url: posters[0].item.pic),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPoster extends StatelessWidget {
  const _MiniPoster({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => Container(
    width: 64,
    height: 96,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      color: WowColors.shell,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.28),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ],
      border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Image.network(
      url,
      fit: BoxFit.cover,
      cacheWidth: 160,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) => Center(
        child: Icon(Icons.movie_outlined, size: 20, color: WowColors.muted),
      ),
    ),
  );
}

/// 专题详情页：点首页「精选专题」卡片进入，完整展示该专题的策展头图与影片墙。
class _TopicDetailView extends StatelessWidget {
  const _TopicDetailView({
    required this.shelf,
    required this.siteCounts,
    required this.onOpenOnline,
  });

  final OnlineTopicShelf shelf;
  final Map<String, int> siteCounts;
  final ValueChanged<OnlineSearchHit> onOpenOnline;

  @override
  Widget build(BuildContext context) {
    final topic = shelf.topic;
    final accent = Color(topic.accentValue);
    final width = MediaQuery.sizeOf(context).width;
    final pad = width < 700 ? 18.0 : 32.0;

    return Scaffold(
      backgroundColor: WowColors.ink,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(topic.name),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(pad, 12, pad, 48),
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(WowSkin.I.spec.radius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    accent.withValues(
                      alpha: WowColors.isLight ? 0.16 : 0.28,
                    ),
                    WowColors.panel,
                  ),
                  WowColors.panel,
                ],
              ),
              border: Border.all(color: accent.withValues(alpha: 0.28)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Eyebrow('${topic.badge} · 共 ${shelf.hits.length} 部'),
                const SizedBox(height: 8),
                Text(
                  topic.name,
                  style: WowType.display(28, FontWeight.w700),
                ),
                if (topic.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    topic.subtitle,
                    style: WowType.body(13, color: WowColors.muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
          WowWaterfall(
            itemCount: shelf.hits.length,
            itemBuilder: (context, n, cellWidth) {
              final hit = shelf.hits[n];
              final sites =
                  siteCounts[WorkAggregator.normalizeTitle(hit.item.name)] ?? 1;
              return OnlineFilmCard(
                hit: hit,
                siteCount: sites,
                onOpen: () => onOpenOnline(hit),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 在线条目的海报卡：支持热播排名徽章、多站热度标记、更新备注条与推荐理由。
class OnlineFilmCard extends StatelessWidget {
  const OnlineFilmCard({
    super.key,
    required this.hit,
    required this.onOpen,
    this.rank,
    this.siteCount = 1,
    this.reason,
  });

  final OnlineSearchHit hit;
  final VoidCallback onOpen;

  /// 若非空，在海报左上角显示热播排名徽章（1/2/3 用主题强调色）。
  final int? rank;

  /// 该片在多少个站点同时可播；>= 2 时右上角标出「N站」。
  final int siteCount;

  /// 推荐理由（如「契合科幻口味」「高分口碑 ★ 8.4」）。
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final item = hit.item;
    final topRank = rank != null && rank! <= 3;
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
                      cacheWidth: 320,
                      filterQuality: RenderPerformance.liteVisuals
                          ? FilterQuality.low
                          : FilterQuality.medium,
                      errorBuilder: (_, _, _) => const _PosterFallback(),
                    )
                  else
                    const _PosterFallback(),
                  // 底部轻遮罩：托住更新集数/画质备注条。
                  if (item.remarks.isNotEmpty)
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 44,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xCC0D1014), Colors.transparent],
                          ),
                        ),
                      ),
                    ),
                  if (rank != null)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: topRank
                              ? WowColors.accent
                              : Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          topRank ? 'TOP $rank' : '#$rank',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: topRank ? WowColors.onAccent : Colors.white,
                          ),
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
                        color: Colors.black.withValues(alpha: 0.58),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        siteCount >= 2 ? '$siteCount站' : '在线',
                        style: const TextStyle(
                          fontSize: 9,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  if (item.remarks.isNotEmpty)
                    Positioned(
                      left: 7,
                      right: 7,
                      bottom: 6,
                      child: Text(
                        item.remarks,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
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
              padding: EdgeInsets.fromLTRB(8, 3, 8, reason == null ? 6 : 2),
              child: Text(
                [
                  if (item.year.isNotEmpty) item.year,
                  if (hit.category.isNotEmpty) hit.category,
                  if (item.score.isNotEmpty) '★ ${item.score}',
                  if (item.year.isEmpty && hit.category.isEmpty) hit.site.name,
                ].take(3).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: WowColors.muted),
              ),
            ),
            if (reason != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                child: Text(
                  reason!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 9.5, color: WowColors.success),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: Color(0xFF101314),
    child: Center(
      child: Icon(Icons.movie_outlined, size: 30, color: Colors.white24),
    ),
  );
}

/// 在线墙的筛选排：分类 / 专题 / 明星，三排各选一个，互斥于「全部」。
/// 只展示当前池子里有真实命中的专题，避免用户点到空壳。
class OnlineFilterChips extends StatelessWidget {
  const OnlineFilterChips({super.key, required this.controller});

  final OnlineFeedController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final filter = controller.filter;
      final actors = controller.actors;
      final availableTopics = controller.feed?.topics ?? const [];
      Widget row(String label, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 0,
          runSpacing: 6,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                label,
                style: WowType.monoLabel(
                  8.5,
                  color: WowColors.fade(0.34),
                  spacing: 2,
                ),
              ),
            ),
            ...chips,
          ],
        ),
      );
      Widget chip(String label, bool selected, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ActionChip(
          label: Text(label, style: const TextStyle(fontSize: 11)),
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
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (controller.catalogCount > 0) ...[
            row('分类', [
              chip(
                '全部',
                filter.isAll,
                () => controller.setFilter(const OnlineWallFilter.all()),
              ),
              chip(
                '最新',
                filter.latest,
                () => controller.setFilter(const OnlineWallFilter.latest()),
              ),
              for (final genre in OnlineGenre.values)
                chip(
                  genre.label,
                  filter.genre == genre,
                  () => controller.setFilter(
                    filter.genre == genre
                        ? const OnlineWallFilter.all()
                        : OnlineWallFilter.genre(genre),
                  ),
                ),
              if (controller.allowNsfw && controller.nsfwCount > 0)
                chip(
                  'NSFW · ${controller.nsfwCount}',
                  filter.nsfw,
                  () => controller.setFilter(
                    filter.nsfw
                        ? const OnlineWallFilter.all()
                        : const OnlineWallFilter.nsfw(),
                  ),
                ),
            ]),
            if (availableTopics.isNotEmpty)
              row('专题', [
                for (final shelf in availableTopics)
                  chip(
                    shelf.topic.name,
                    filter.topic?.name == shelf.topic.name,
                    () => controller.setFilter(
                      filter.topic?.name == shelf.topic.name
                          ? const OnlineWallFilter.all()
                          : OnlineWallFilter.topic(shelf.topic),
                    ),
                  ),
              ]),
            if (actors.isNotEmpty)
              row('明星', [
                for (final entry in actors)
                  chip(
                    entry.key,
                    filter.actor == entry.key,
                    () => controller.setFilter(
                      filter.actor == entry.key
                          ? const OnlineWallFilter.all()
                          : OnlineWallFilter.actor(entry.key),
                    ),
                  ),
              ]),
          ],
        ],
      );
    },
  );
}
