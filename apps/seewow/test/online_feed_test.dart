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
      expect(controller.feed!.keywords, contains('科幻'));
      expect(site.id, isNotEmpty);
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
