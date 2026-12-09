import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/playback/playback_gestures.dart';

void main() {
  var taps = 0, doubles = 0, unmute = 0, vBegins = 0;
  double? wheel, seek;

  Future<void> mount(WidgetTester tester) async {
    taps = doubles = unmute = vBegins = 0;
    wheel = null;
    seek = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaybackGestures(
            locked: false,
            position: 100,
            duration: 600,
            onSeek: (v) => seek = v,
            onPreview: (_) {},
            onTap: () => taps++,
            onUnmute: () => unmute++,
            onDoubleTap: () => doubles++,
            onWheel: (dy) => wheel = dy,
            onToggleLock: () {},
            onVerticalBegin: (_) => vBegins++,
            onVerticalUpdate: (_, _) {},
            onVerticalEnd: () {},
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
  }

  testWidgets('鼠标单击立刻响应，不等 300ms', (tester) async {
    await mount(tester);
    await tester.tapAt(const Offset(300, 300), kind: PointerDeviceKind.mouse);
    expect(taps, 1, reason: '松开即触发');
    expect(unmute, 0);
    expect(doubles, 0);
  });

  testWidgets('鼠标双击触发双击动作，单击各触发一次', (tester) async {
    await mount(tester);
    await tester.tapAt(const Offset(300, 300), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(300, 300), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 400));
    expect(doubles, 1);
    expect(taps, 2);
    expect(unmute, 0, reason: '鼠标双击不再取消静音');
  });

  testWidgets('鼠标竖拖不调亮度/音量，也不跳进度', (tester) async {
    await mount(tester);
    final gesture = await tester.startGesture(
      const Offset(100, 400),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(0, -120));
    await gesture.up();
    expect(vBegins, 0);
    expect(seek, isNull);
  });

  testWidgets('滚轮交给 onWheel', (tester) async {
    await mount(tester);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(const Offset(300, 300));
    await tester.pump();
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -3)));
    await tester.pump();
    expect(wheel, -3);
  });

  testWidgets('触屏双击仍然是取消静音', (tester) async {
    await mount(tester);
    await tester.tapAt(const Offset(300, 300));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(300, 300));
    await tester.pump(const Duration(milliseconds: 350));
    expect(unmute, 1);
    expect(doubles, 0);
  });
}
