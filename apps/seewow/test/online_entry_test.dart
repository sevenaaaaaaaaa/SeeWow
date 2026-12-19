import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seewow/app/app_shell.dart';
import 'package:seewow/data/iptv_store.dart';
import 'package:seewow/data/library_store.dart';
import 'package:seewow/data/online_source_store.dart';
import 'package:seewow/design/liquid_nav.dart';

/// 手机底部导航固定五席：首页 / 在线 / 片库 / 助手 / 更多。
/// 五席语义统一、永不变形，点击「更多」单击即开，站在二级页再点「更多」仍能重新展开。
void main() {
  testWidgets('手机底部导航固定五席，在线与更多一点直达且不变形', (tester) async {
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

    final bar = find.byType(LiquidTabBar);
    for (final label in const ['首页', '在线', '片库', '助手', '更多']) {
      expect(
        find.descendant(of: bar, matching: find.text(label)),
        findsOneWidget,
        reason: '底部导航应固定展示「$label」',
      );
    }

    // 点「在线」直达在线搜片页。
    await tester.tap(find.descendant(of: bar, matching: find.text('在线')));
    await tester.pumpAndSettle();
    expect(find.text('片名搜索'), findsOneWidget);
    expect(find.textContaining('问一遍已启用的'), findsOneWidget);

    // 点「更多」单击直达分类抽屉，选择「短剧」进入短剧页。
    final moreTab = find.descendant(of: bar, matching: find.text('更多'));
    await tester.tap(moreTab);
    await tester.pumpAndSettle();
    expect(find.text('频道与影院管理'), findsOneWidget);
    await tester.tap(find.text('短剧').last);
    await tester.pumpAndSettle();

    // 站在二级页时，第五席仍固定叫「更多」，不会变形为「短剧」。
    expect(
      find.descendant(of: bar, matching: find.text('更多')),
      findsOneWidget,
      reason: '第五席永不变形',
    );
    expect(
      find.descendant(of: bar, matching: find.text('短剧')),
      findsNothing,
      reason: '底部导航不应随页面变身成「短剧」',
    );

    // 站在二级页时再次点击「更多」（allowRetap），仍可立即弹出抽屉切到其它频道。
    await tester.tap(moreTab);
    await tester.pumpAndSettle();
    expect(find.text('频道与影院管理'), findsOneWidget);
    expect(find.text('直播'), findsOneWidget);
    expect(find.text('片源与订阅'), findsOneWidget);
  });
}
