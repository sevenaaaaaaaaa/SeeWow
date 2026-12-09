import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/playback/playback_gestures.dart';

void main() {
  testWidgets('位置走通知器：按下时读的是最新值，不是上一次重建时的旧值', (tester) async {
    final position = ValueNotifier<double>(100);
    addTearDown(position.dispose);
    double? seek;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaybackGestures(
            locked: false,
            // 故意给一个陈旧的 position：给了通知器就应当以通知器为准。
            position: 0,
            positionListenable: position,
            duration: 600,
            onSeek: (v) => seek = v,
            onPreview: (_) {},
            onTap: () {},
            onUnmute: () {},
            onToggleLock: () {},
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );

    // 播放位置在两次重建之间跳了：通知器更新，界面不重建。
    position.value = 300;
    await tester.pump();

    final gesture = await tester.startGesture(const Offset(300, 300));
    await gesture.moveBy(const Offset(300, 0));
    expect(seek, isNull, reason: '拖动中只预览，松手才提交');
    await gesture.up();
    expect(seek, greaterThan(300), reason: '起点应是通知器的最新值 300');
  });

  testWidgets('没给通知器时仍然用 position', (tester) async {
    double? seek;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaybackGestures(
            locked: false,
            position: 100,
            duration: 600,
            onSeek: (v) => seek = v,
            onPreview: (_) {},
            onTap: () {},
            onUnmute: () {},
            onToggleLock: () {},
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(const Offset(300, 300));
    await gesture.moveBy(const Offset(300, 0));
    await gesture.up();
    expect(seek, greaterThan(100));
  });
}
