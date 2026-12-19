import 'dart:async';

import 'package:flutter/foundation.dart';

import '../agent/agent_controller.dart';
import '../data/library_store.dart';
import '../data/online_source_store.dart';
import '../domain/library_intelligence.dart';
import '../domain/media_item.dart';
import '../domain/online_source.dart';
import 'cms_vod_client.dart';
import 'online_catalog.dart';
import 'online_vod_service.dart';
import 'work_aggregator.dart';

/// 千人千面的在线源内容墙。
///
/// 数据来自用户已导入的采集站（分类浏览是纯 HTTP 直连）；排序信号全部
/// 在本机：口味偏好、观看历史与喜欢、不感兴趣，以及 Agent 最近任务里
/// 说出的类型词与片名。不把任何浏览数据发给第三方——发出的只有原本
/// 就会发给这些采集站的分类请求。
///
/// 在线源是「资源展示位置」的一部分：这份 feed 被「为你放映」「媒体库」
/// 当作货架内容消费，而不是被隔离在在线源页里等人来搜。
class OnlineFeed {
  const OnlineFeed({
    required this.picks,
    required this.dramaPicks,
    required this.keywords,
    required this.siteCount,
    this.heroPicks = const [],
    this.hotPicks = const [],
    this.topics = const [],
    this.siteCounts = const {},
    this.failures = const {},
  });

  /// 综合口味排序后的在线推荐。
  final List<OnlineSearchHit> picks;

  /// 在线短剧货架（用户明确点过「短剧」这条线，保留独立货架）。
  final List<OnlineSearchHit> dramaPicks;

  /// 首页首推焦点候选（跨站热度、海报完整度、简介与口味加权，去重且题材分散）。
  final List<OnlineSearchHit> heroPicks;

  /// 最近热播（跨站覆盖数、更新时间、近期年份与连载/高清备注综合排序）。
  final List<OnlineSearchHit> hotPicks;

  /// 精选专题货架（仅保留有真实片源命中的专题）。
  final List<OnlineTopicShelf> topics;

  /// 规范化片名 → 出现的不同站点数（用于标记「多站热播」）。
  final Map<String, int> siteCounts;

  /// 本次用了哪些信号词。展示在货架副标题里，排序对用户可解释。
  final List<String> keywords;

  final int siteCount;
  final Map<String, String> failures;

  bool get isEmpty =>
      picks.isEmpty &&
      dramaPicks.isEmpty &&
      heroPicks.isEmpty &&
      hotPicks.isEmpty;

  int sitesFor(OnlineSearchHit hit) =>
      siteCounts[WorkAggregator.normalizeTitle(hit.item.name)] ?? 1;
}

/// 从 Agent 最近任务提炼在线浏览信号。只认类型词与明确点出的片名，
/// 不把整句口语当关键词去撞采集站。
List<OnlineFeedSignal> agentSignals(List<AgentRun> runs, {int max = 3}) {
  const lexicon = [
    '科幻', '喜剧', '动作', '爱情', '悬疑', '惊悚', '动画', '纪录片',
    '战争', '奇幻', '剧情', '犯罪', '冒险', '恐怖', '家庭', '历史',
    '古装', '武侠', '灾难', '西部', '音乐', '短剧',
  ];
  final found = <String>[];
  final titles = <String>[];
  for (final run in runs) {
    final prompt = run.prompt;
    for (final genre in lexicon) {
      if (prompt.contains(genre) && found.length < max) {
        found.add(genre);
      }
    }
    for (final match in RegExp(r'[《「]([^《」]{2,24})[》」]').allMatches(prompt)) {
      final title = match.group(1)?.trim();
      if (title != null && title.isNotEmpty) titles.add(title);
    }
  }
  return [
    for (final genre in found) OnlineFeedSignal(genre, isTitle: false),
    for (final title in titles.take(max)) OnlineFeedSignal(title, isTitle: true),
  ];
}

class OnlineFeedSignal {
  const OnlineFeedSignal(this.word, {required this.isTitle});
  final String word;
  final bool isTitle;
}

/// 纯排序逻辑，方便单测：给信号与候选，出排好序、去过重的货架。
class OnlineFeedEngine {
  /// 浏览用关键词：Agent 里说过的类型优先，其次口味偏好，最后兜底短剧。
  List<String> keywords(Set<String> tasteGenres, List<OnlineFeedSignal> signals) {
    final ordered = <String>[];
    for (final signal in signals) {
      if (!signal.isTitle && !ordered.contains(signal.word)) {
        ordered.add(signal.word);
      }
    }
    for (final genre in tasteGenres) {
      if (!ordered.contains(genre)) ordered.add(genre);
    }
    if (!ordered.contains('短剧')) ordered.add('短剧');
    return ordered.take(4).toList();
  }

  /// 排序信号：
  /// - 分类命中口味 / Agent 类型词：+4
  /// - 片名含 Agent 点过的片名：+3（想看的续集或同系列）
  /// - 片名与看过的片名同根（去季集噪声后互相包含）：+2.5
  /// - 片名含口味类型词：每命中 +0.5
  /// - 片库已有同名片：−6（在家看的不推在线版）
  /// - 不感兴趣的同名片：−12
  List<OnlineSearchHit> rank(
    Iterable<OnlineSearchHit> hits, {
    required Set<String> preferredGenres,
    required Set<String> watchedTitles,
    required Set<String> dislikedTitles,
    required Set<String> libraryTitles,
    required List<OnlineFeedSignal> signals,
    int limit = 18,
  }) {
    final scored = <(OnlineSearchHit, double)>[];
    for (final hit in hits) {
      final name = WorkAggregator.normalizeTitle(hit.item.name);
      if (name.isEmpty) continue;
      var score = 0.0;
      final category = WorkAggregator.normalizeTitle(hit.category);
      for (final genre in preferredGenres) {
        if (category.contains(WorkAggregator.normalizeTitle(genre))) {
          score += 4;
          break;
        }
      }
      for (final signal in signals) {
        if (signal.isTitle && name.contains(WorkAggregator.normalizeTitle(signal.word))) {
          score += 3;
        }
      }
      for (final watched in watchedTitles) {
        if (watched.isEmpty) continue;
        if (name.contains(watched) || watched.contains(name)) score += 2.5;
      }
      for (final genre in preferredGenres) {
        if (name.contains(WorkAggregator.normalizeTitle(genre))) score += 0.5;
      }
      if (dislikedTitles.contains(name)) score -= 12;
      if (libraryTitles.contains(name)) score -= 6;
      scored.add((hit, score));
    }
    scored.sort((a, b) {
      final order = b.$2.compareTo(a.$2);
      if (order != 0) return order;
      final ay = int.tryParse(a.$1.item.year) ?? 0;
      final by = int.tryParse(b.$1.item.year) ?? 0;
      return by.compareTo(ay);
    });
    final seen = <String>{};
    final picks = <OnlineSearchHit>[];
    for (final (hit, _) in scored) {
      final key =
          '${WorkAggregator.normalizeTitle(hit.item.name)}|${hit.item.year}';
      if (!seen.add(key)) continue;
      picks.add(hit);
      if (picks.length >= limit) break;
    }
    return picks;
  }

  /// 跨站同名同年去重，并统计每部片在多少个不同站点上出现过。
  /// 同组重复条目里择优选出资料最完整的那条（有海报 > 有简介 > 有备注/演员/更新时间），
  /// 避免首页海报墙因为先回包的无图站点而出现大片灰卡。
  ({List<OnlineSearchHit> catalog, Map<String, int> siteCounts})
  deduplicateAndScoreSites(Iterable<OnlineSearchHit> pool) {
    final siteIdsByTitle = <String, Set<String>>{};
    final bestByKey = <String, OnlineSearchHit>{};
    final bestScoreByKey = <String, int>{};
    final order = <String>[];

    int richness(OnlineSearchHit hit) {
      var score = 0;
      if (hit.item.pic.trim().isNotEmpty) score += 4;
      if (hit.item.cleanSynopsis.length >= 12) score += 2;
      if (hit.item.remarks.trim().isNotEmpty) score += 1;
      if (hit.item.actor.trim().isNotEmpty) score += 1;
      if (hit.item.updatedAt.trim().isNotEmpty) score += 1;
      if (hit.item.year.trim().isNotEmpty) score += 1;
      return score;
    }

    for (final hit in pool) {
      final norm = WorkAggregator.normalizeTitle(hit.item.name);
      if (norm.isEmpty) continue;
      (siteIdsByTitle[norm] ??= <String>{}).add(hit.site.id);
      final key = '$norm|${hit.item.year}';
      final r = richness(hit);
      final prev = bestScoreByKey[key];
      if (prev == null) {
        order.add(key);
        bestByKey[key] = hit;
        bestScoreByKey[key] = r;
      } else if (r > prev) {
        bestByKey[key] = hit;
        bestScoreByKey[key] = r;
      }
    }

    return (
      catalog: [for (final key in order) bestByKey[key]!],
      siteCounts: {
        for (final entry in siteIdsByTitle.entries)
          entry.key: entry.value.length,
      },
    );
  }

  /// 「最近热播」排序：跨站共识（多个站同时在更）+ 更新时间新鲜度 + 近期年份
  /// + 连载/高清备注 + 封面完整度。
  List<OnlineSearchHit> rankHot(
    Iterable<OnlineSearchHit> hits, {
    required Map<String, int> siteCounts,
    required Set<String> dislikedTitles,
    DateTime? now,
    int limit = 16,
  }) {
    final clock = now ?? DateTime.now();
    final currentYear = clock.year;
    final scored = <(OnlineSearchHit, double)>[];
    for (final hit in hits) {
      final norm = WorkAggregator.normalizeTitle(hit.item.name);
      if (norm.isEmpty) continue;
      var score = 0.0;
      final sites = siteCounts[norm] ?? 1;
      if (sites > 1) score += (sites - 1) * 4.5;

      final year = int.tryParse(hit.item.year) ?? 0;
      if (year >= currentYear) {
        score += 5.0;
      } else if (year == currentYear - 1) {
        score += 3.0;
      } else if (year == currentYear - 2) {
        score += 1.0;
      }

      final updated = hit.item.updatedTime;
      if (updated != null) {
        final days = clock.difference(updated).inDays.abs();
        if (days <= 3) {
          score += 4.0;
        } else if (days <= 14) {
          score += 2.5;
        } else if (days <= 45) {
          score += 1.0;
        }
      }

      final remarks = hit.item.remarks;
      if (RegExp(r'更新至|连载|第\d+集|新更').hasMatch(remarks)) {
        score += 2.5;
      } else if (RegExp(r'HD|4K|蓝光|超清|抢先|全\d+集|正片', caseSensitive: false)
          .hasMatch(remarks)) {
        score += 1.2;
      }

      if (hit.item.pic.trim().isNotEmpty) score += 3.0;
      final rating = double.tryParse(hit.item.score) ?? 0;
      if (rating >= 7.5) score += 1.5;
      if (dislikedTitles.contains(norm)) score -= 15;

      scored.add((hit, score));
    }

    scored.sort((a, b) {
      final order = b.$2.compareTo(a.$2);
      if (order != 0) return order;
      final ay = int.tryParse(a.$1.item.year) ?? 0;
      final by = int.tryParse(b.$1.item.year) ?? 0;
      return by.compareTo(ay);
    });

    final seen = <String>{};
    final result = <OnlineSearchHit>[];
    for (final (hit, _) in scored) {
      final norm = WorkAggregator.normalizeTitle(hit.item.name);
      if (!seen.add(norm)) continue;
      result.add(hit);
      if (result.length >= limit) break;
    }
    return result;
  }

  /// 「首页首推」筛选：优先有海报、有简介、跨站热播、近期上映且契合口味的长片/剧集，
  /// 并在前 5 位尽量分散题材，避免五张首推全是同一种类型。
  List<OnlineSearchHit> rankHero(
    Iterable<OnlineSearchHit> hits, {
    required Map<String, int> siteCounts,
    required Set<String> preferredGenres,
    required Set<String> dislikedTitles,
    required Set<String> libraryTitles,
    DateTime? now,
    int limit = 5,
  }) {
    final clock = now ?? DateTime.now();
    final currentYear = clock.year;
    final nonDrama = [
      for (final hit in hits)
        if (classifyCategory(hit.category) != OnlineGenre.shortDrama) hit,
    ];
    final candidates = nonDrama.isNotEmpty ? nonDrama : hits.toList();

    final scored = <(OnlineSearchHit, double)>[];
    for (final hit in candidates) {
      final norm = WorkAggregator.normalizeTitle(hit.item.name);
      if (norm.isEmpty) continue;
      var score = 0.0;
      if (hit.item.pic.trim().isNotEmpty) score += 8.0;
      if (hit.item.cleanSynopsis.length >= 16) score += 3.0;
      if (hit.item.remarks.trim().isNotEmpty) score += 1.0;

      final sites = siteCounts[norm] ?? 1;
      if (sites > 1) score += (sites - 1) * 3.5;

      final year = int.tryParse(hit.item.year) ?? 0;
      if (year >= currentYear) {
        score += 4.0;
      } else if (year == currentYear - 1) {
        score += 2.5;
      }

      final cat = WorkAggregator.normalizeTitle(hit.category);
      for (final g in preferredGenres) {
        if (cat.contains(WorkAggregator.normalizeTitle(g))) {
          score += 2.5;
          break;
        }
      }

      final rating = double.tryParse(hit.item.score) ?? 0;
      if (rating >= 7.5) score += 2.0;
      if (dislikedTitles.contains(norm)) score -= 20;
      if (libraryTitles.contains(norm)) score -= 3;

      scored.add((hit, score));
    }

    scored.sort((a, b) {
      final order = b.$2.compareTo(a.$2);
      if (order != 0) return order;
      final ay = int.tryParse(a.$1.item.year) ?? 0;
      final by = int.tryParse(b.$1.item.year) ?? 0;
      return by.compareTo(ay);
    });

    final seen = <String>{};
    final result = <OnlineSearchHit>[];
    final genreCounts = <OnlineGenre, int>{};
    final deferred = <OnlineSearchHit>[];

    for (final (hit, _) in scored) {
      final norm = WorkAggregator.normalizeTitle(hit.item.name);
      if (!seen.add(norm)) continue;
      final g = classifyCategory(hit.category);
      if ((genreCounts[g] ?? 0) < 2) {
        genreCounts[g] = (genreCounts[g] ?? 0) + 1;
        result.add(hit);
      } else {
        deferred.add(hit);
      }
      if (result.length >= limit) break;
    }
    for (final hit in deferred) {
      if (result.length >= limit) break;
      result.add(hit);
    }
    return result;
  }
}

enum OnlineFeedState { idle, loading, ready, failed }

/// 控制器：把两个 store 与 Agent 记录的信号接进引擎，带 TTL 缓存。
/// 首页与媒体库只读 [state] / [feed]，需要换内容时调 [refresh]。
class OnlineFeedController extends ChangeNotifier {
  OnlineFeedController(
    this._online,
    this._library,
    this._agent, {
    OnlineVodService? service,
    this.ttl = const Duration(minutes: 30),
    this.allowNsfw = false,
  }) : _service = service ?? OnlineVodService() {
    _online.addListener(_scheduleRefresh);
  }

  final OnlineSourceStore _online;
  final LibraryStore _library;
  final AgentController _agent;
  final OnlineVodService _service;
  final Duration ttl;
  OnlineFeedState _state = OnlineFeedState.idle;
  OnlineFeed? _feed;
  DateTime _refreshedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;
  Timer? _debounce;
  int _generation = 0;

  /// 全量编目池（跨站同名同年去重后）：分类筛选 / 专题 / 明星的底料。
  List<OnlineSearchHit> _catalogAll = const [];
  final Map<OnlineGenre, List<OnlineSearchHit>> _catalogByGenre = {};
  OnlineWallFilter _filter = const OnlineWallFilter.all();

  /// NSFW 隔离池：伦理 / 福利等分类与强成人标记的内容一律进这里，
  /// 永不出现在主空间的墙、专题、明星与推荐里；解耦空间（allowNsfw）
  /// 通过 NSFW 筛选位单独查看。
  List<OnlineSearchHit> _nsfwAll = const [];

  /// 编目时是否保留 NSFW 隔离池的查看入口。主空间恒为 false；
  /// 解耦空间置 true——NSFW 不是消失，是被移到该在的地方。
  final bool allowNsfw;

  int get nsfwCount => _nsfwAll.length;

  /// 当前生效的墙面筛选。首页与媒体库共享同一个选择。
  OnlineWallFilter get filter => _filter;

  void setFilter(OnlineWallFilter value) {
    if (_filter.identicalTo(value)) return;
    _filter = value;
    notifyListeners();
  }

  int get catalogCount => _catalogAll.length;

  /// 明星索引：按编目池出场次数排序的前几位。
  List<MapEntry<String, int>> get actors => topActors(_catalogAll);

  /// 按当前筛选出的在线条目；「全部」返回空表（调用方回退到本地+在线
  /// 混排墙），其余都按年份倒序——最新上映 / 最新剧集排前面。
  /// NSFW 筛选从隔离池取数，永远摸不到干净池。
  List<OnlineSearchHit> filteredOnline() {
    final source = _filter.nsfw ? _nsfwAll : _catalogAll;
    final hits = [
      for (final hit in source)
        if (_filter.matches(hit)) hit,
    ];
    hits.sort(
      (a, b) => (int.tryParse(b.item.year) ?? 0)
          .compareTo(int.tryParse(a.item.year) ?? 0),
    );
    return hits;
  }

  /// 打开详情时合并同名的全部编目候选，多站择优。
  List<OnlineSearchHit> get catalogAll => _catalogAll;

  OnlineFeedState get state => _state;
  OnlineFeed? get feed => _feed;

  /// 站点被启用/停用后稍等片刻再刷新，连点几下不会并发刷四遍。
  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () {
      if (_state == OnlineFeedState.ready ||
          _state == OnlineFeedState.failed) {
        refresh(force: true);
      }
    });
  }

  Future<void> refresh({bool force = false}) async {
    if (_disposed) return;
    final fresh = DateTime.now().difference(_refreshedAt) < ttl;
    if (!force && fresh && _state == OnlineFeedState.ready) return;
    final sites = _online.enabledSites;
    if (sites.isEmpty) {
      _state = OnlineFeedState.idle;
      _feed = null;
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    _state = OnlineFeedState.loading;
    notifyListeners();

    final engine = OnlineFeedEngine();
    final taste = _library.taste;
    final signals = agentSignals(_agent.runs);
    final keywords = engine.keywords(taste.genres.toSet(), signals);
    final watchedTitles = {
      // 看过（有真实进度或最近播过）与喜欢的片名都算「兴趣根」：
      // 续集、同系列、同名改编更容易命中。
      for (final item in _library.items)
        if (item.position > 30 ||
            item.isFavorite ||
            taste.lastPlayed.containsKey(item.id))
          WorkAggregator.normalizeTitle(item.showTitle ?? item.title),
    }..removeWhere((name) => name.isEmpty);
    final dislikedTitles = {
      for (final id in taste.dislikedIds)
        WorkAggregator.normalizeTitle(_library.byId(id)?.showTitle ?? _library.byId(id)?.title ?? ''),
    }..removeWhere((name) => name.isEmpty);
    final libraryTitles = {
      for (final item in _library.items)
        WorkAggregator.normalizeTitle(item.showTitle ?? item.title),
    }..removeWhere((name) => name.isEmpty);

    try {
      // 全量编目：每个站点先抓一页全站最新更新（最近热播的一手来源），再按大类
      // 取前 3 个命中分类的第一页（每站最多 4 次请求，控制网络开销）。
      // 编目结果在站点回包过程中渐进构建并推送到首页，不必干等最慢站点超时。
      final pool = <OnlineSearchHit>[];
      final nsfwPool = <OnlineSearchHit>[];
      final failures = <String, String>{};
      var cursor = 0;
      var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

      void publishSnapshot({required bool isFinal}) {
        if (_disposed || generation != _generation) return;
        final dedup = engine.deduplicateAndScoreSites(pool);
        final catalog = dedup.catalog;
        final siteCounts = dedup.siteCounts;
        _catalogAll = catalog;
        _nsfwAll = engine.deduplicateAndScoreSites(nsfwPool).catalog;
        _catalogByGenre
          ..clear()
          ..addEntries([
            for (final genre in OnlineGenre.values)
              MapEntry(
                genre,
                [
                  for (final hit in catalog)
                    if (classifyCategory(hit.category) == genre) hit,
                ],
              ),
          ]);

        final rankedPicks = engine.rank(
          [
            for (final hit in catalog)
              if (classifyCategory(hit.category) != OnlineGenre.shortDrama) hit,
          ],
          preferredGenres: taste.genres.toSet(),
          watchedTitles: watchedTitles,
          dislikedTitles: dislikedTitles,
          libraryTitles: libraryTitles,
          signals: signals,
          limit: 24,
        );
        final rankedDrama = engine.rank(
          [
            for (final hit in catalog)
              if (classifyCategory(hit.category) == OnlineGenre.shortDrama) hit,
          ],
          preferredGenres: taste.genres.toSet(),
          watchedTitles: watchedTitles,
          dislikedTitles: dislikedTitles,
          libraryTitles: libraryTitles,
          signals: signals,
          limit: 12,
        );
        final dramaNames = {
          for (final hit in rankedDrama)
            WorkAggregator.normalizeTitle(hit.item.name),
        };
        final dedupPicks = [
          for (final hit in rankedPicks)
            if (!dramaNames.contains(WorkAggregator.normalizeTitle(hit.item.name)))
              hit,
        ];
        final heroPicks = engine.rankHero(
          catalog,
          siteCounts: siteCounts,
          preferredGenres: taste.genres.toSet(),
          dislikedTitles: dislikedTitles,
          libraryTitles: libraryTitles,
        );
        final hotPicks = engine.rankHot(
          [
            for (final hit in catalog)
              if (classifyCategory(hit.category) != OnlineGenre.shortDrama) hit,
          ],
          siteCounts: siteCounts,
          dislikedTitles: dislikedTitles,
        );
        final topics = buildTopicShelves(catalog);

        final nextFeed = OnlineFeed(
          picks: dedupPicks,
          dramaPicks: rankedDrama,
          heroPicks: heroPicks,
          hotPicks: hotPicks,
          topics: topics,
          siteCounts: siteCounts,
          keywords: keywords,
          siteCount: sites.length,
          failures: Map.unmodifiable(failures),
        );
        if (isFinal) {
          _feed = nextFeed;
          _state = nextFeed.isEmpty
              ? OnlineFeedState.failed
              : OnlineFeedState.ready;
          _refreshedAt = DateTime.now();
          notifyListeners();
        } else if (!nextFeed.isEmpty) {
          _feed = nextFeed;
          notifyListeners();
        }
      }

      void collectItems(
        OnlineSite site,
        List<CmsVodItem> items,
        String fallbackCategory,
      ) {
        for (final item in items) {
          if (!item.hasPlayableSource) continue;
          final hit = OnlineSearchHit(
            site,
            item,
            category: item.typeName.isEmpty ? fallbackCategory : item.typeName,
          );
          if (looksNsfw(hit)) {
            nsfwPool.add(hit);
          } else {
            pool.add(hit);
          }
        }
      }

      Future<void> catalogWorker() async {
        while (true) {
          final index = cursor++;
          if (index >= sites.length) return;
          final site = sites[index];
          final client = _service.clientForSite(site);
          try {
            // 先拉全站最新一页：这是「最近热播」最真实的一手新鲜源。
            try {
              final latestItems = await client
                  .list(page: 1)
                  .timeout(_service.perSiteTimeout);
              collectItems(site, latestItems, '');
            } catch (_) {
              // 个别站点不带分类 id 不返列表，回落到分类抓取。
            }
            final categories = await client
                .categories()
                .timeout(_service.perSiteTimeout);
            // 按站点索引轮转采样顺序：保证电影/剧集之外，短剧、动漫、综艺、纪录片
            // 在跨站编目时都能稳定出货，同时每站请求数仍控制在 4 次以内。
            final genres = OnlineGenre.values;
            final rotated = [
              for (var i = 0; i < genres.length; i++)
                genres[(i + index) % genres.length],
            ];
            final chosen = <CmsVodCategory>[];
            for (final genre in rotated) {
              final match = categories.firstWhere(
                (category) => classifyCategory(category.name) == genre,
                orElse: () => const CmsVodCategory(-1, ''),
              );
              if (match.id > 0) chosen.add(match);
              if (chosen.length >= 3) break;
            }
            for (final category in chosen) {
              final items = await client
                  .list(categoryId: category.id)
                  .timeout(_service.perSiteTimeout);
              collectItems(site, items, category.name);
            }
          } on TimeoutException {
            failures[site.name] = '超时未响应';
          } on FormatException catch (error) {
            failures[site.name] = error.message;
          } catch (_) {
            failures[site.name] = '无法连接';
          } finally {
            client.close();
            if (generation == _generation && !_disposed) {
              final now = DateTime.now();
              if (pool.isNotEmpty &&
                  (_feed == null ||
                      now.difference(lastEmit) >=
                          const Duration(milliseconds: 700))) {
                lastEmit = now;
                publishSnapshot(isFinal: false);
              }
            }
          }
        }
      }

      await Future.wait(
        List.generate(
          _service.concurrency.clamp(1, sites.length),
          (_) => catalogWorker(),
        ),
      );
      if (_disposed || generation != _generation) return;
      publishSnapshot(isFinal: true);
    } on TimeoutException {
      if (generation != _generation || _disposed) return;
      if (_feed == null) _state = OnlineFeedState.failed;
      notifyListeners();
    } catch (_) {
      if (generation != _generation || _disposed) return;
      // 网络全挂时保留上一份内容；第一次就挂则如实报失败。
      if (_feed == null) _state = OnlineFeedState.failed;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _online.removeListener(_scheduleRefresh);
    super.dispose();
  }
}

/// 给控制器用的条目名（详情/播放入口由调用方自己组装 MediaItem）。
extension OnlineFeedItemLookup on LibraryStore {
  MediaItem? byId(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }
}

/// 首页瀑布流的一个格子：要么是本地条目，要么是在线条目。
class WallEntry {
  const WallEntry.local(MediaItem this.local, this.score)
      : online = null,
        isOnline = false;
  const WallEntry.online(OnlineSearchHit this.online, this.score)
      : local = null,
        isOnline = true;

  final MediaItem? local;
  final OnlineSearchHit? online;
  final bool isOnline;
  final double score;

  String get name => isOnline
      ? (online?.item.name ?? '')
      : (local?.showTitle ?? local?.title ?? '');
}

/// 千人千面瀑布流的混排器。
///
/// 只做打分合并不硬性配额：本地第 i 名 = base × (n−i)/n 递减；在线第 j 名 =
/// onlineBase × (m−j)/m + floor。floor 保证在线内容永远压得住本地尾部的
/// 长尾（否则本地片库一大，在线推荐一整页都轮不上——那又退回「隔离在
/// 单独页里」的老问题）；顶部则由最强信号说了算。片库已有同名的在线
/// 条目直接出局：墙是发现位，不重复陈列家里的货。
List<WallEntry> mixWall(
  List<FilmPick> localPicks,
  List<OnlineSearchHit> onlinePicks, {
  required Set<String> libraryTitles,
  double localBase = 20,
  double onlineBase = 16,
  double onlineFloor = 6,
  int limit = 60,
}) {
  final entries = <WallEntry>[];
  final localCount = localPicks.length;
  for (var i = 0; i < localCount; i++) {
    entries.add(
      WallEntry.local(
        localPicks[i].item,
        localBase * (localCount - i) / localCount,
      ),
    );
  }
  final onlineCount = onlinePicks.length;
  for (var j = 0; j < onlineCount; j++) {
    final hit = onlinePicks[j];
    final name = WorkAggregator.normalizeTitle(hit.item.name);
    if (libraryTitles.contains(name)) continue;
    entries.add(
      WallEntry.online(
        hit,
        onlineFloor +
            onlineBase * (onlineCount - j) / (onlineCount == 0 ? 1 : onlineCount),
      ),
    );
  }
  entries.sort((a, b) {
    final order = b.score.compareTo(a.score);
    if (order != 0) return order;
    return a.isOnline ? 1 : -1;
  });
  return entries.take(limit).toList();
}
