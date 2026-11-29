import 'package:flutter/material.dart';

/// 轻量瀑布流电视墙。
///
/// 不引第三方包：格子等宽、高度由宽高比算出，按「最短列优先」落位后
/// 每列纵向排开即可精确排布。列数自适应屏宽——桌面拉宽时海报变小变密，
/// 才有 Infuse / Apple TV 那种整面墙的感觉，而不是几张大海报漂在空白里。
///
/// 父级负责滚动（放在 ListView / CustomScrollView 里即可）；组件自身只算
/// 布局，无状态、无手势。
class WowWaterfall extends StatelessWidget {
  const WowWaterfall({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.aspectRatioOf,
    this.columns,
    this.minCellWidth = 168,
    this.maxColumns = 8,
    this.crossAxisSpacing = 14,
    this.mainAxisSpacing = 14,
  });

  final int itemCount;

  /// (context, index, cellWidth) → 格子内容。
  final Widget Function(BuildContext, int, double) itemBuilder;

  /// index → 格子宽高比（宽 / 高）。海报卡统一给 160 / 310 ≈ 0.52；
  /// 不传则全部按 [kDefaultWallAspect]。
  final double Function(int index)? aspectRatioOf;

  /// 固定列数；不传按屏宽与 [minCellWidth] 自适应。
  final int? columns;

  final double minCellWidth;
  final int maxColumns;
  final double crossAxisSpacing;
  final double mainAxisSpacing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final count = columns ?? ((width / minCellWidth).floor().clamp(2, maxColumns));
      final gaps = (count - 1) * crossAxisSpacing;
      final cellWidth = (width - gaps) / count;
      final heights = List.filled(count, 0.0);
      final buckets = List.generate(count, (_) => <Widget>[]);
      for (var index = 0; index < itemCount; index++) {
        var shortest = 0;
        for (var c = 1; c < count; c++) {
          if (heights[c] < heights[shortest]) shortest = c;
        }
        final aspect = aspectRatioOf?.call(index) ?? kWallCellAspect;
        buckets[shortest].add(Padding(
          padding: EdgeInsets.only(bottom: mainAxisSpacing),
          child: SizedBox(
            width: cellWidth,
            child: AspectRatio(aspectRatio: aspect, child: itemBuilder(context, index, cellWidth)),
          ),
        ));
        heights[shortest] += cellWidth / aspect + mainAxisSpacing;
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var c = 0; c < count; c++) ...[
            if (c > 0) SizedBox(width: crossAxisSpacing),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: buckets[c])),
          ],
        ],
      );
    },
  );
}

/// 墙面格子的默认宽高比：与货架海报卡（160 × 310）一致，两种容器混排
/// 时不换气质。
const double kWallCellAspect = 160 / 310;
