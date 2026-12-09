import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 桌面输入的两件基础件：键盘焦点守卫、滚轮横滑。
///
/// 都是无状态的小部件，页面只管包一层；判定逻辑写成静态函数，测试直接打这里。

/// 键盘焦点是不是落在某个文本输入里（TextField / TextFormField / 搜索框）。
///
/// 播放器的单键快捷键（s 存帧、m 静音、b 设 AB 点、l 锁屏…）挂在外层 [Focus]
/// 上，键事件从焦点节点一路向上冒泡，所以陪看浮窗里打字也会命中它们——拼音
/// 输入一样会中。判定只看主焦点的上下文是不是 [EditableText]。
bool textInputHasFocus() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  if (context.widget is EditableText) return true;
  return context.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// 鼠标滚轮滚不动横向行。
///
/// 横向 [Scrollable] 只认滚动信号的横向分量（见 SDK 的
/// `_pointerSignalEventDelta`），竖向的滚轮信号它不登记，于是被外层的纵向
/// 页面接走——用户在「继续观看」上滚轮，滚的是整页。
///
/// 包在横向列表外面即可。只有「真的能横向滚」时才向
/// [PointerSignalResolver] 登记：滚到头就把事件留给外层页面，不会出现
/// 「横向到底、页面也不动」的死区。触控板的横向滑动不接管，列表自己会处理。
class WheelToHorizontal extends StatelessWidget {
  const WheelToHorizontal({super.key, required this.child});

  final Widget child;

  /// 鼠标滚轮一格给的 delta 很小（1–3），按 96px 一格换算；
  /// 触控板是连续的大 delta，原样使用。
  static double pixelsFor(double delta) =>
      delta.abs() < 12 ? delta.sign * 96 : delta;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.deferToChild,
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      final dy = event.scrollDelta.dy;
      if (dy == 0) return;
      final position = horizontalPositionOf(context);
      if (position == null) return;
      final target = (position.pixels + pixelsFor(dy))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (target == position.pixels) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        if (position.hasPixels) position.jumpTo(target);
      });
    },
    child: child,
  );

  /// 这层里最外层的横向滚动位置；没有横向列表时返回 null。
  static ScrollPosition? horizontalPositionOf(BuildContext context) {
    ScrollPosition? found;
    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is Scrollable && widget.axis == Axis.horizontal) {
        final state = (element as StatefulElement).state;
        if (state is ScrollableState && state.position.hasContentDimensions) {
          found = state.position;
          return;
        }
      }
      element.visitChildElements(visit);
    }

    context.visitChildElements(visit);
    return found;
  }
}
