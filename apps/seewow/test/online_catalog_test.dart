import 'package:flutter_test/flutter_test.dart';

import 'package:seewow/domain/online_source.dart';
import 'package:seewow/sources/cms_vod_client.dart';
import 'package:seewow/sources/online_catalog.dart';
import 'package:seewow/sources/online_vod_service.dart';

OnlineSearchHit _hit(
  String name, {
  String category = '',
  String actor = '',
  String year = '',
}) => OnlineSearchHit(
  const OnlineSite(id: 's', name: '站点', api: 'https://s.test/api'),
  CmsVodItem(
    id: name,
    name: name,
    year: year,
    pic: '',
    actor: actor,
    content: '',
  ),
  category: category,
);

void main() {
  _nsfwTests();
  group('classifyCategory', () {
    test('站点五花八门的分类名归入六大类', () {
      expect(classifyCategory('科幻片'), OnlineGenre.movie);
      expect(classifyCategory('动作片'), OnlineGenre.movie);
      expect(classifyCategory('国产剧'), OnlineGenre.series);
      expect(classifyCategory('欧美剧'), OnlineGenre.series);
      expect(classifyCategory('短剧'), OnlineGenre.shortDrama);
      expect(classifyCategory('微短剧'), OnlineGenre.shortDrama);
      expect(classifyCategory('综艺'), OnlineGenre.variety);
      expect(classifyCategory('真人秀'), OnlineGenre.variety);
      expect(classifyCategory('动漫'), OnlineGenre.anime);
      expect(classifyCategory('日番'), OnlineGenre.anime);
      expect(classifyCategory('纪录片'), OnlineGenre.documentary);
      expect(classifyCategory('NBA'), OnlineGenre.movie, reason: '未知分类兜底归电影');
    });

    test('「短剧」先于「剧」判断', () {
      expect(classifyCategory('古装短剧'), OnlineGenre.shortDrama);
    });
  });

  group('topActors', () {
    test('按出场次数排序，过滤碎名字', () {
      final actors = topActors([
        _hit('甲', actor: '张三,李四,王五'),
        _hit('乙', actor: '张三 / 李四'),
        _hit('丙', actor: '张三'),
        _hit('丁', actor: '仅此一次的临时演员'),
      ]);
      expect(actors.first.key, '张三');
      expect(actors.first.value, 3);
      expect(actors.map((e) => e.key), contains('李四'));
      expect(actors.map((e) => e.key), isNot(contains('仅此一次的临时演员')));
    });
  });

  group('OnlineWallFilter', () {
    test('分类筛选只留对应大类', () {
      const filter = OnlineWallFilter.genre(OnlineGenre.variety);
      expect(filter.matches(_hit('某综艺', category: '综艺')), isTrue);
      expect(filter.matches(_hit('某电影', category: '科幻片')), isFalse);
    });

    test('专题按片名或分类关键词命中', () {
      const topic = OnlineTopic('超英宇宙', ['超英', '漫威']);
      expect(
        const OnlineWallFilter.topic(topic).matches(_hit('漫威：终局')),
        isTrue,
      );
      expect(
        const OnlineWallFilter.topic(topic).matches(
          _hit('别的片', category: '超英片'),
        ),
        isTrue,
      );
      expect(
        const OnlineWallFilter.topic(topic).matches(_hit('家常便饭')),
        isFalse,
      );
    });

    test('明星按演员字段精确匹配', () {
      const filter = OnlineWallFilter.actor('张三');
      expect(filter.matches(_hit('甲', actor: '张三,李四')), isTrue);
      expect(filter.matches(_hit('甲', actor: '张三丰,李四')), isFalse);
    });

    test('identicalTo 用于去重通知', () {
      const a = OnlineWallFilter.genre(OnlineGenre.anime);
      const b = OnlineWallFilter.genre(OnlineGenre.anime);
      const c = OnlineWallFilter.latest();
      expect(a.identicalTo(b), isTrue);
      expect(a.identicalTo(c), isFalse);
    });
  });

  group('buildTopicShelves', () {
    test('只收有命中的专题，关键词不足时自动补大类专题', () {
      final shelves = buildTopicShelves([
        _hit('星际远航', category: '科幻片', year: '2026'),
        _hit('太空漫游', category: '科幻片', year: '2025'),
        _hit('雨夜迷案', category: '悬疑剧', year: '2026'),
        _hit('城市探案', category: '国产剧', year: '2025'),
      ]);
      final names = shelves.map((s) => s.topic.name).toList();
      expect(names, contains('太空科幻'));
      expect(names, contains('悬案迷踪'));
      expect(shelves.every((s) => s.hits.isNotEmpty), isTrue);
    });
  });
}

void _nsfwTests() {
  test('伦理/福利分类与强成人标记识别为 NSFW', () {
    expect(looksNsfw(_hit('某片', category: '伦理片')), isTrue);
    expect(looksNsfw(_hit('某片', category: '福利')), isTrue);
    expect(looksNsfw(_hit('[无码]某片')), isTrue);
    expect(looksNsfw(_hit('成人礼', category: '剧情片')), isFalse,
        reason: '「成人」必须锚定在词首才算标记，避免误杀「成人礼」');
    expect(looksNsfw(_hit('星际穿越', category: '科幻片')), isFalse);
  });

  test('NSFW 筛选匹配隔离池条目', () {
    const filter = OnlineWallFilter.nsfw();
    expect(filter.matches(_hit('某片', category: '伦理片')), isTrue);
    expect(filter.matches(_hit('星际穿越', category: '科幻片')), isFalse);
  });
}
