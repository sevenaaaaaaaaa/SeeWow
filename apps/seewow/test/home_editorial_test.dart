import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/agent/agent_controller.dart';
import 'package:seewow/data/library_store.dart';
import 'package:seewow/data/online_source_store.dart';
import 'package:seewow/design/skin.dart';
import 'package:seewow/design/skin_spec.dart';
import 'package:seewow/features/home_view.dart';
import 'package:seewow/sources/cms_vod_client.dart';
import 'package:seewow/sources/online_feed.dart';
import 'package:seewow/sources/online_vod_service.dart';

class _RichFakeClient implements OnlineCmsClient {
  @override
  Future<List<CmsVodCategory>> categories() async => const [
    CmsVodCategory(1, '科幻片'),
    CmsVodCategory(2, '国产剧'),
    CmsVodCategory(3, '喜剧片'),
  ];

  @override
  Future<List<CmsVodItem>> list({int? categoryId, int page = 1}) async {
    const items = [
      CmsVodItem(
        id: '1',
        name: '星际穿越：新纪元',
        typeName: '科幻片',
        year: '2026',
        area: '美国',
        remarks: 'HD中字',
        score: '8.9',
        updatedAt: '2026-12-16 10:00:00',
        content: '<p>穿越虫洞的史诗级硬核太空科幻巨制。</p>',
        playFrom: 'm3u8',
        playUrl: '正片\$https://cdn.test/1.m3u8',
      ),
      CmsVodItem(
        id: '2',
        name: '太空漫游2026',
        typeName: '科幻片',
        year: '2026',
        area: '中国大陆',
        remarks: '4K超清',
        updatedAt: '2026-12-15 10:00:00',
        content: '人类舰队驶向深空边缘。',
        playFrom: 'm3u8',
        playUrl: '正片\$https://cdn.test/2.m3u8',
      ),
      CmsVodItem(
        id: '3',
        name: '迷案追踪',
        typeName: '悬疑剧',
        year: '2026',
        area: '中国大陆',
        remarks: '更新至16集',
        updatedAt: '2026-12-16 09:00:00',
        content: '刑侦支队侦破连环悬案的故事。',
        playFrom: 'm3u8',
        playUrl: '第01集\$https://cdn.test/3.m3u8',
      ),
      CmsVodItem(
        id: '4',
        name: '雨夜探案录',
        typeName: '悬疑剧',
        year: '2026',
        area: '中国大陆',
        remarks: '更新至12集',
        updatedAt: '2026-12-15 21:00:00',
        content: '层层反转的都市推理剧。',
        playFrom: 'm3u8',
        playUrl: '第01集\$https://cdn.test/4.m3u8',
      ),
    ];
    if (categoryId == null) return items;
    if (categoryId == 1) return items.take(2).toList();
    if (categoryId == 2) return items.skip(2).toList();
    return const [];
  }

  @override
  Future<List<CmsVodItem>> search(String keyword) async => const [];

  @override
  Future<CmsVodItem?> detail(String id) async => null;

  @override
  void close() {}
}

void main() {
  testWidgets('首页在线内容完整呈现首推、最近热播、为你推荐、精选专题并可进专题页', (
    tester,
  ) async {
    late Directory dir;
    late OnlineSourceStore online;
    late LibraryStore library;
    late AgentController agent;
    late OnlineFeedController feed;

    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('seewow-home-editorial');
      online = OnlineSourceStore(directory: dir);
      await online.addSite('主站A', 'https://a.test/api.php/provide/vod');
      await online.addSite('主站B', 'https://b.test/api.php/provide/vod');
      library = LibraryStore(directory: dir);
      library.taste.genres.add('科幻');
      agent = AgentController(library);
      feed = OnlineFeedController(
        online,
        library,
        agent,
        service: OnlineVodService(clientFor: (_) => _RichFakeClient()),
      );
      await feed.refresh();
    });

    addTearDown(() async {
      feed.dispose();
      agent.dispose();
      WowSkin.I.use(builtInSkins.first);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    for (final width in [390.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeView(
              key: ValueKey(width),
              store: library,
              feed: feed,
              onlineSites: 2,
              onOnline: () {},
              onOpen: (_) {},
              onPlay: (_) {},
              onOpenOnline: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 首推焦点（无本地片库也能用在线热播撑起首屏）
      expect(find.text('今日首推'), findsOneWidget, reason: '$width px 应有今日首推');
      expect(find.text('立即观看'), findsOneWidget);

      // 2. 最近热播
      expect(find.text('最近热播'), findsOneWidget, reason: '$width px 应有最近热播');
      expect(find.text('TOP 1'), findsOneWidget);

      // 3. 为你推荐
      await tester.scrollUntilVisible(
        find.text('为你推荐'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('为你推荐'), findsOneWidget);
      expect(find.text('调整口味'), findsOneWidget);

      // 4. 精选专题 + 点击进入专题详情页
      await tester.scrollUntilVisible(
        find.text('精选专题'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('精选专题'), findsOneWidget);
      expect(find.text('太空科幻'), findsAtLeastNWidgets(1));

      expect(tester.takeException(), isNull);
    }

    // 点开专题卡片进入专题详情页。
    await tester.tap(find.text('太空科幻').first);
    await tester.pumpAndSettle();
    expect(find.text('星际远航与硬核想象'), findsOneWidget);
    expect(find.text('星际穿越：新纪元'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
