import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:seewow/agent/agent_controller.dart';
import 'package:seewow/data/library_store.dart';
import 'package:seewow/data/online_source_store.dart';
import 'package:seewow/domain/library_intelligence.dart';
import 'package:seewow/domain/media_item.dart';
import 'package:seewow/domain/online_source.dart';
import 'package:seewow/sources/cms_vod_client.dart';
import 'package:seewow/sources/online_feed.dart';
import 'package:seewow/sources/online_vod_service.dart';

OnlineSearchHit _hit(
  String name, {
  String category = '',
  String site = 's1',
  String year = '',
}) => OnlineSearchHit(
  OnlineSite(id: site, name: '站点$site', api: 'https://$site.test/api'),
  CmsVodItem(
    id: '$site-$name',
    name: name,
    year: year,
    pic: '',
    content: '',
  ),
  category: category,
);

class _FakeClient implements OnlineCmsClient {
  _FakeClient(this.categoryTable, this.byCategory);

  @override
  Future<List<CmsVodCategory>> categories() async => categoryTable;

  final List<CmsVodCategory> categoryTable;
  final Map<String, List<CmsVodItem>> byCategory;

  @override
  Future<List<CmsVodItem>> list({int? categoryId, int page = 1}) async {
    final name = categoryTable
        .where((c) => c.id == categoryId)
        .map((c) => c.name)
        .firstOrNull;
    return byCategory[name ?? ''] ?? const [];
  }

  @override
  Future<List<CmsVodItem>> search(String keyword) async => const [];

  @override
  Future<CmsVodItem?> detail(String id) => Future.value(null);

  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _mixerTests();

  group('agentSignals', () {
    test('从最近任务提炼类型词与点名的片名', () {
      final runs = [
        AgentRun(
          id: '1',
          prompt: '按我的口味生成科幻片单',
          mode: '本地规则',
          steps: const [],
        ),
        AgentRun(
          id: '2',
          prompt: '找一部像《流浪地球2》那样的悬疑电影',
          mode: 'AI 模型',
          steps: const [],
        ),
      ];
      final signals = agentSignals(runs);
      final genres = signals
          .where((s) => !s.isTitle)
          .map((s) => s.word)
          .toSet();
      final titles = signals
          .where((s) => s.isTitle)
          .map((s) => s.word)
          .toList();
      expect(genres, containsAll(['科幻', '悬疑']));
      expect(titles, contains('流浪地球2'));
    });

    test('没有任务时信号为空', () {
      expect(agentSignals(const []), isEmpty);
    });
  });

  group('OnlineFeedEngine', () {
    final engine = OnlineFeedEngine();

    test('关键词：Agent 类型优先，口味次之，短剧兜底', () {
      final keywords = engine.keywords({'喜剧', '科幻'}, [
        const OnlineFeedSignal('战争', isTitle: false),
      ]);
      expect(keywords.first, '战争');
      // 口味保持调用方给的顺序（Set 插入序）。
      expect(keywords, containsAllInOrder(['喜剧', '科幻']));
      expect(keywords.last, '短剧');
      expect(keywords.length, 4);
    });

    test('排序：分类命中、看过的同根片加分，片库已有的压下去', () {
      final ranked = engine.rank(
        [
          _hit('星际穿越', category: '科幻'),
          _hit('星际穿越2', category: '剧情'),
          _hit('都市情缘', category: '剧情'),
          _hit('甜蜜家园', category: '科幻'),
        ],
        preferredGenres: {'科幻'},
        watchedTitles: {'星际穿越'},
        dislikedTitles: {'甜蜜家园'},
        libraryTitles: {'都市情缘'},
        signals: const [],
      );
      // 星际穿越2：同根 +2.5；星际穿越：分类科幻 +4；甜蜜家园被不感兴趣压制；
      // 都市情缘在片库里 −6。
      expect(ranked.first.item.name, '星际穿越');
      expect(
        ranked.map((h) => h.item.name),
        containsAllInOrder(['星际穿越', '星际穿越2']),
      );
      expect(ranked.last.item.name, '甜蜜家园');
    });

    test('同名片名跨站去重，只保留一个', () {
      final ranked = engine.rank(
        [
          _hit('流浪地球', site: 's1'),
          _hit('流浪地球', site: 's2'),
          _hit('流 浪 地 球', site: 's3'),
        ],
        preferredGenres: const {},
        watchedTitles: const {},
        dislikedTitles: const {},
        libraryTitles: const {},
        signals: const [],
      );
      expect(ranked, hasLength(1));
    });

    test('limit 生效', () {
      final ranked = engine.rank(
        [for (var n = 0; n < 30; n++) _hit('片$n', category: '科幻')],
        preferredGenres: {'科幻'},
        watchedTitles: const {},
        dislikedTitles: const {},
        libraryTitles: const {},
        signals: const [],
        limit: 18,
      );
      expect(ranked, hasLength(18));
    });
  });

  group('OnlineFeedController', () {
    test('没有启用站点时保持 idle，不发起请求', () async {
      final dir = await Directory.systemTemp.createTemp('seewow-feed');
      final online = OnlineSourceStore(directory: dir);
      final library = LibraryStore(directory: Directory.systemTemp);
      final agent = AgentController(library);
      final controller = OnlineFeedController(online, library, agent);
      addTearDown(() {
        controller.dispose();
        agent.dispose();
        dir.delete(recursive: true);
      });
      await controller.refresh();
      expect(controller.state, OnlineFeedState.idle);
      expect(controller.feed, isNull);
    });

    test('有站点时按口味拉分类并产出货架', () async {
      final dir = await Directory.systemTemp.createTemp('seewow-feed');
      final online = OnlineSourceStore(directory: dir);
      await online.addSite('测试站', 'https://feed.test/api.php/provide/vod');
      final library = LibraryStore(directory: Directory.systemTemp);
      library.taste.genres.add('科幻');
      final agent = AgentController(library);
      final site = online.enabledSites.single;
      final controller = OnlineFeedController(
        online,
        library,
        agent,
        service: OnlineVodService(
          clientFor: (_) => _FakeClient(
            const [CmsVodCategory(6, '科幻片')],
            {
              '科幻片': [
                const CmsVodItem(
                  id: 'v1',
                  name: '银河漫游',
                  year: '2024',
                  pic: '',
                  content: '',
                  playFrom: 'lzm3u8',
                  playUrl: '第01集\$https://cdn.test/1.m3u8',
                ),
              ],
            },
          ),
        ),
      );
      addTearDown(() {
        controller.dispose();
        agent.dispose();
        dir.delete(recursive: true);
      });
      await controller.refresh();
      expect(controller.state, OnlineFeedState.ready);
      expect(controller.feed, isNotNull);
      expect(controller.feed!.picks.single.item.name, '银河漫游');
      expect(controller.feed!.heroPicks.single.item.name, '银河漫游');
      expect(controller.feed!.hotPicks.single.item.name, '银河漫游');
      expect(controller.feed!.topics, isNotEmpty);
      expect(controller.feed!.keywords, contains('科幻'));
      expect(site.id, isNotEmpty);
    });
  });

  group('首推与最近热播排序', () {
    final engine = OnlineFeedEngine();

    OnlineSearchHit richHit(
      String name, {
      String site = 's1',
      String category = '电影',
      String year = '2026',
      String pic = 'https://img.test/a.jpg',
      String remarks = '',
      String updatedAt = '',
      String content = '',
      String score = '',
    }) => OnlineSearchHit(
      OnlineSite(id: site, name: '站点$site', api: 'https://$site.test/api'),
      CmsVodItem(
        id: '$site-$name',
        name: name,
        year: year,
        pic: pic,
        remarks: remarks,
        updatedAt: updatedAt,
        content: content,
        score: score,
      ),
      category: category,
    );

    test('跨站去重保留资料更全的条目，并统计不同站点数', () {
      final result = engine.deduplicateAndScoreSites([
        richHit('星河战舰', site: 's1', pic: '', content: ''),
        richHit(
          '星河战舰',
          site: 's2',
          pic: 'https://img.test/star.jpg',
          content: '<p>跨越星系的硬核科幻史诗巨制。</p>',
          remarks: 'HD中字',
        ),
        richHit('星河战舰', site: 's3', pic: ''),
      ]);
      expect(result.catalog, hasLength(1));
      expect(result.catalog.single.item.pic, 'https://img.test/star.jpg');
      expect(result.siteCounts['星河战舰'], 3);
    });

    test('最近热播优先多站热播、近期更新与连载备注', () {
      final now = DateTime(2026, 12, 16);
      final hot = engine.rankHot(
        [
          richHit('老电影', year: '2018', updatedAt: '2024-01-01', pic: ''),
          richHit(
            '正在热播剧',
            category: '国产剧',
            year: '2026',
            updatedAt: '2026-12-15 20:00:00',
            remarks: '更新至18集',
          ),
          richHit('普通新片', year: '2025', updatedAt: '2026-10-01'),
        ],
        siteCounts: const {'正在热播剧': 4, '普通新片': 1, '老电影': 1},
        dislikedTitles: const {},
        now: now,
      );
      expect(hot.first.item.name, '正在热播剧');
      expect(hot.last.item.name, '老电影');
    });

    test('首页首推优先有海报与简介的影片，并尽量分散题材', () {
      final now = DateTime(2026, 12, 16);
      final heroes = engine.rankHero(
        [
          richHit('无图片', pic: '', category: '电影'),
          richHit(
            '科幻大片',
            category: '科幻片',
            content: '人类首次抵达比邻星的硬核太空冒险故事。',
            score: '8.8',
          ),
          richHit(
            '悬疑热剧',
            category: '国产剧',
            content: '一桩跨越十年的尘封旧案在雨夜重现。',
          ),
          richHit(
            '口碑动漫',
            category: '国漫',
            content: '少年踏上星海修仙与守护家园的漫长旅途。',
          ),
        ],
        siteCounts: const {'科幻大片': 3, '悬疑热剧': 2, '口碑动漫': 2},
        preferredGenres: const {'科幻'},
        dislikedTitles: const {},
        libraryTitles: const {},
        now: now,
        limit: 3,
      );
      expect(heroes.first.item.name, '科幻大片');
      expect(heroes.map((h) => h.item.name), isNot(contains('无图片')));
    });
  });
}

void _mixerTests() {
  FilmPick pick(String title) => FilmPick(
    MediaItem(
      id: 'local-$title',
      sourceId: 's',
      kind: MediaKind.movie,
      title: title,
      locator: '/tmp/$title.mkv',
    ),
    10,
    '口味',
  );

  test('混排：在线有地板分，本地长尾压不住在线头部', () {
    final wall = mixWall(
      [for (var n = 0; n < 10; n++) pick('本地$n')],
      [_hit('在线甲'), _hit('在线乙')],
      libraryTitles: {},
    );
    // 在线头部（16+8=24）应排在本地头部（20）之前。
    expect(wall.first.name, '在线甲');
    // 在线条目没有被本地长尾挤光：墙里至少 2 条在线。
    expect(wall.where((e) => e.isOnline).length, 2);
  });

  test('混排：片库已有同名的在线条目出局', () {
    final wall = mixWall(
      [pick('地球大炮')],
      [_hit('地球大炮'), _hit('云海漂流')],
      libraryTitles: {'地球大炮'},
    );
    expect(wall.where((e) => e.isOnline).map((e) => e.name), ['云海漂流']);
  });

  test('混排：limit 截断且按分排序', () {
    final wall = mixWall(
      [for (var n = 0; n < 30; n++) pick('本地$n')],
      [for (var n = 0; n < 30; n++) _hit('在线$n')],
      libraryTitles: {},
      limit: 20,
    );
    expect(wall, hasLength(20));
    for (var n = 1; n < wall.length; n++) {
      expect(wall[n - 1].score >= wall[n].score, isTrue);
    }
  });
}
