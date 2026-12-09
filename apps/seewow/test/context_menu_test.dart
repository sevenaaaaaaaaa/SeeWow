import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/design/context_menu.dart';

void main() {
  testWidgets('右键弹出菜单，选中后回调', (tester) async {
    var picked = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: WowContextMenu(
              entries: [
                WowMenuEntry(
                  label: '加入待看',
                  icon: Icons.bookmark_border_rounded,
                  onTap: () => picked = 'watchlist',
                ),
                WowMenuEntry(label: '查看详情', onTap: () => picked = 'detail'),
              ],
              child: const SizedBox(
                width: 240,
                height: 240,
                child: ColoredBox(color: Color(0xFF224466)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tapAt(
      const Offset(400, 300),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.text('加入待看'), findsOneWidget);
    expect(find.text('查看详情'), findsOneWidget);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(picked, 'detail');
  });

  testWidgets('没有条目时不弹菜单', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: WowContextMenu(
              entries: const [],
              child: const SizedBox(width: 240, height: 240),
            ),
          ),
        ),
      ),
    );
    await tester.tapAt(
      const Offset(400, 300),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<int>), findsNothing);
  });
}
