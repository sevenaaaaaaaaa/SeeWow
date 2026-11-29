import 'online_vod_service.dart';
import 'work_aggregator.dart';

/// 在线内容的大分类。苹果 CMS 各站分类名五花八门（动作片 / 科幻片 /
/// 国产剧 / 日番…），用关键词表归到固定六大类；墙上的分类筛选、专题
/// 与明星索引都基于它。
enum OnlineGenre {
  movie('电影'),
  series('剧集'),
  variety('综艺'),
  anime('动漫'),
  documentary('纪录片'),
  shortDrama('短剧');

  const OnlineGenre(this.label);
  final String label;
}

/// 把站点分类名归到大类。顺序即优先级：「短剧」要先于「剧」判断；
/// 兜底归入电影——CMS 的未知分类绝大多数是电影。
OnlineGenre classifyCategory(String categoryName) {
  final name = categoryName.trim().toLowerCase();
  if (name.contains('短剧')) return OnlineGenre.shortDrama;
  if (name.contains('纪录') || name.contains('纪实')) {
    return OnlineGenre.documentary;
  }
  if (name.contains('综艺') ||
      name.contains('真人秀') ||
      name.contains('脱口秀')) {
    return OnlineGenre.variety;
  }
  if (name.contains('动漫') || name.contains('动画') || name.contains('番')) {
    return OnlineGenre.anime;
  }
  if (name.contains('剧')) return OnlineGenre.series;
  return OnlineGenre.movie;
}

/// 粗筛 NSFW：采集站的伦理 / 福利 / 成人分类与少数强标记词。
/// 宁可漏收不可误伤——主墙少收一部比错杀一部可接受（误杀的仍能在
/// 在线源页按片名搜到）。分类名可信度高，「成人 / 限制级」只认分类；
/// 片名只认无歧义的 av / 无码 / 有码 / nsfw / r18，不做语义联想。
bool looksNsfw(OnlineSearchHit hit) {
  final category = hit.category.toLowerCase();
  if (RegExp('伦理|福利|成人|限制级|nsfw|r18|18\\+').hasMatch(category)) {
    return true;
  }
  final name = hit.item.name.toLowerCase();
  return RegExp(r'(^|[\s\[\(【·])(av|无码|有码|nsfw|r18)').hasMatch(name);
}

/// 关键词预设的专题：片名或分类名命中任一关键词即入选。
/// 内容来自已抓取的分类池（本机过滤，不虚构）；池太薄时如实显示少量。
class OnlineTopic {
  const OnlineTopic(this.name, this.keywords);
  final String name;
  final List<String> keywords;
}

const List<OnlineTopic> presetTopics = [
  OnlineTopic('超英宇宙', ['超英', '超级英雄', '漫威', 'DC', '英雄']),
  OnlineTopic('太空科幻', ['太空', '星际', '星球', '科幻', '宇宙']),
  OnlineTopic('悬案迷踪', ['悬疑', '推理', '迷案', '犯罪', '凶手', '探案']),
  OnlineTopic('恋爱剧场', ['恋爱', '爱情', '甜宠', '心动', '婚']),
  OnlineTopic('开怀大笑', ['喜剧', '搞笑', '爆笑', '开心']),
  OnlineTopic('国漫动画', ['国漫', '动画', '漫画', '斗罗', '魔道', '灵笼']),
];

/// 片名或分类名命中专题关键词？
bool matchesTopic(OnlineSearchHit hit, OnlineTopic topic) {
  final name = WorkAggregator.normalizeTitle(hit.item.name);
  final category = WorkAggregator.normalizeTitle(hit.category);
  for (final keyword in topic.keywords) {
    final key = WorkAggregator.normalizeTitle(keyword);
    if (key.isEmpty) continue;
    if (name.contains(key) || category.contains(key)) return true;
  }
  return false;
}

/// 某位明星是否出演该条目（演员字段按分隔符切开后精确匹配）。
bool matchesActor(OnlineSearchHit hit, String actor) {
  final target = actor.trim();
  if (target.isEmpty) return false;
  for (final name in hit.item.actor.split(RegExp(r'[,，/|、\s]+'))) {
    if (name.trim() == target) return true;
  }
  return false;
}

/// 从内容池统计明星出场次数：演员字段切开后计数，返回前 [limit] 位。
/// 只收 2–12 字的名字，过滤掉空串与整段介绍。
List<MapEntry<String, int>> topActors(
  Iterable<OnlineSearchHit> hits, {
  int limit = 12,
  int minAppearances = 2,
}) {
  final counts = <String, int>{};
  for (final hit in hits) {
    for (final name in hit.item.actor.split(RegExp(r'[,，/|、\s]+'))) {
      final actor = name.trim();
      if (actor.isEmpty || actor.length < 2 || actor.length > 12) continue;
      counts[actor] = (counts[actor] ?? 0) + 1;
    }
  }
  final sorted = counts.entries.toList()
    ..sort((a, b) {
      final order = b.value.compareTo(a.value);
      if (order != 0) return order;
      return a.key.compareTo(b.key);
    });
  return [
    for (final entry in sorted)
      if (entry.value >= minAppearances) entry,
  ].take(limit).toList();
}

/// 墙上的一条筛选：分类 / 专题 / 明星 / 最新 / NSFW 隔离区，
/// 同一时刻只生效一个。
/// [latest] 不是过滤而是排序——全部内容按年份倒序（最新上映 / 最新剧集）。
class OnlineWallFilter {
  const OnlineWallFilter.all()
      : genre = null,
        topic = null,
        actor = null,
        latest = false,
        nsfw = false;
  const OnlineWallFilter.latest()
      : genre = null,
        topic = null,
        actor = null,
        latest = true,
        nsfw = false;
  const OnlineWallFilter.genre(OnlineGenre this.genre)
      : topic = null,
        actor = null,
        latest = false,
        nsfw = false;
  const OnlineWallFilter.topic(OnlineTopic this.topic)
      : genre = null,
        actor = null,
        latest = false,
        nsfw = false;
  const OnlineWallFilter.actor(String this.actor)
      : genre = null,
        topic = null,
        latest = false,
        nsfw = false;

  /// NSFW 隔离区：只在解耦空间的控制器上可选（allowNsfw = true）。
  const OnlineWallFilter.nsfw()
      : genre = null,
        topic = null,
        actor = null,
        latest = false,
        nsfw = true;

  final OnlineGenre? genre;
  final OnlineTopic? topic;
  final String? actor;
  final bool latest;
  final bool nsfw;

  bool get isAll =>
      genre == null && topic == null && actor == null && !latest && !nsfw;

  bool identicalTo(OnlineWallFilter other) =>
      genre == other.genre &&
      latest == other.latest &&
      actor == other.actor &&
      nsfw == other.nsfw &&
      topic?.name == other.topic?.name;

  /// 该条目是否入选（latest 恒真，它只影响排序）。
  bool matches(OnlineSearchHit hit) {
    if (nsfw) return looksNsfw(hit);
    if (genre != null) return classifyCategory(hit.category) == genre;
    if (topic != null) return matchesTopic(hit, topic!);
    if (actor != null) return matchesActor(hit, actor!);
    return true;
  }

  /// 筛选按钮上的字。
  String get label {
    if (genre != null) return genre!.label;
    if (topic != null) return topic!.name;
    if (actor != null) return actor!;
    if (nsfw) return 'NSFW';
    return latest ? '最新' : '全部';
  }
}

