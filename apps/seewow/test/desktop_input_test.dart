import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/design/desktop_input.dart';

void main() {
  testWidgets('焦点在输入框里时 textInputHasFocus 为真，否则为假', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Focus(autofocus: true, child: const Text('占位')),
              const TextField(),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(textInputHasFocus(), isFalse);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(textInputHasFocus(), isTrue);
  });

  testWidgets('竖向滚轮滚横向行；滚到头把事件让给外层', (tester) async {
    final horizontal = ScrollController();
    addTearDown(horizontal.dispose);
    // 外层的「页面」用一个只登记不滚动的监听器代替：真实的外层 ListView
    // 会把横向行滚出视口并销毁它，测试就再也读不到它的位置了。
    var outerHandled = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                GestureBinding.instance.pointerSignalResolver.register(
                  event,
                  (_) => outerHandled++,
                );
              }
            },
            child: SizedBox(
              height: 200,
              child: WheelToHorizontal(
                child: ListView(
                  controller: horizontal,
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < 10; i++)
                      SizedBox(
                        width: 200,
                        height: 200,
                        child: Text('卡片 $i'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(find.byType(WheelToHorizontal)));
    await tester.pump();

    // 鼠标滚轮一格：delta 很小，按 96px 一格换算。
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 3)));
    await tester.pump();
    expect(horizontal.offset, 96);
    expect(outerHandled, 0, reason: '横向行能滚时，事件不该漏给外层');

    // 触控板：连续的大 delta 原样使用。
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
    await tester.pump();
    expect(horizontal.offset, 216);
    expect(outerHandled, 0);

    // 往回滚一格：负方向。
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -3)));
    await tester.pump();
    expect(horizontal.offset, 120);

    // 滚到头：横向不再动，事件让给外层。
    final max = horizontal.position.maxScrollExtent;
    for (var i = 0; i < 20; i++) {
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 200)));
      await tester.pump();
    }
    expect(horizontal.offset, max);
    expect(outerHandled, greaterThan(0), reason: '滚到头之后事件要让给外层');
  });

  test('pixelsFor：滚轮一格按 96px，触控板原样', () {
    expect(WheelToHorizontal.pixelsFor(3), 96);
    expect(WheelToHorizontal.pixelsFor(-2), -96);
    expect(WheelToHorizontal.pixelsFor(120), 120);
    expect(WheelToHorizontal.pixelsFor(0), 0);
  });
}
