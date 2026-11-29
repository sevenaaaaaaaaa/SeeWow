import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/app/app_shell.dart';
import 'package:seewow/data/iptv_store.dart';
import 'package:seewow/data/library_store.dart';
import 'package:seewow/data/online_source_store.dart';
import 'package:seewow/design/liquid_nav.dart';
import 'package:seewow/domain/online_source.dart';

/// 1.21.2 把源包塞进了包里，入口却留在「更多」弹层：底部第 5 席写着「短剧」，
/// 要点两次才到「在线源」，首页一个字没提。这条测试钉住入口本身——源包再好，
/// 找不到就等于没有。
///
/// 1.21.7：「片源与订阅」是配置而不是内容，撤出导航改由顶栏进入，空出的
/// 第 4 席交给「在线源」。断言从「第五席」挪到「常驻席」，要钉的意图没变：
/// 手机上一眼看得见、一点就进去。
void main() {
  testWidgets('手机宽度下，「在线源」常驻导航，一点直达', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final online = OnlineSourceStore.empty();
    await online.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: AppShell(
            store: LibraryStore(),
            iptv: IPTVStore(),
            online: online,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();

    // 「在线源」是常驻席，不是藏在「更多」弹层里的东西。
    final seat = find.descendant(
      of: find.byType(LiquidTabBar),
      matching: find.text('在线源'),
    );
    expect(seat, findsOneWidget, reason: '导航里要常驻「在线源」');
    // 片源与订阅撤出导航后，座位上不该再出现「片源」。
    expect(
      find.descendant(of: find.byType(LiquidTabBar), matching: find.text('片源')),
      findsNothing,
      reason: '「片源与订阅」不再占导航席',
    );

    await tester.tap(seat);
    await tester.pumpAndSettle();

    // 进来就是可搜的页面：搜索模式与空态说明在。站数不再印在页头
    // （首页「在线采集站」直达条与「站点与导入」里都有），页头只留
    // 模式切换与搜索，不再用大标题占首屏。
    expect(find.text('片名搜索'), findsOneWidget);
    // 「短剧」在模式 chip 与导航席各出现一次。
    expect(find.text('短剧'), findsAtLeastNWidgets(1));
    expect(find.textContaining('SITES'), findsNothing);
    expect(find.textContaining('问一遍已启用的'), findsOneWidget);
  });
}
