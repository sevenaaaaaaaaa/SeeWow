import 'package:flutter/material.dart';

import 'tokens.dart';

/// 右键菜单里的一条。
class WowMenuEntry {
  const WowMenuEntry({required this.label, this.icon, this.onTap});

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
}

/// 在指针处弹一个 SeeWow 风格的菜单；选中后回调，返回是否选了东西。
///
/// [globalPosition] 是右键按下时的全局坐标。菜单贴着指针落位，出了屏幕由
/// [showMenu] 自己往里收。
Future<bool> showWowContextMenu(
  BuildContext context,
  Offset globalPosition,
  List<WowMenuEntry> entries,
) async {
  if (entries.isEmpty) return false;
  final overlay =
      Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
  if (overlay == null || !overlay.hasSize) return false;
  final local = overlay.globalToLocal(globalPosition);
  final selected = await showMenu<int>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromPoints(local, local),
      Offset.zero & overlay.size,
    ),
    color: WowColors.panel,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: WowColors.line),
    ),
    items: [
      for (var i = 0; i < entries.length; i++)
        PopupMenuItem<int>(
          value: i,
          height: 40,
          child: Row(
            children: [
              if (entries[i].icon != null) ...[
                Icon(entries[i].icon, size: 17, color: WowColors.muted),
                const SizedBox(width: 10),
              ],
              Flexible(child: Text(entries[i].label, style: WowType.body(13))),
            ],
          ),
        ),
    ],
  );
  if (selected == null || !context.mounted) return false;
  entries[selected].onTap?.call();
  return true;
}

/// 给一块内容挂上右键菜单（鼠标副键）。
///
/// 只接副键：触屏的长按归各自的页面管，不在这里抢。菜单为空时等于不包。
class WowContextMenu extends StatelessWidget {
  const WowContextMenu({super.key, required this.child, required this.entries});

  final Widget child;
  final List<WowMenuEntry> entries;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.deferToChild,
    onSecondaryTapDown: entries.isEmpty
        ? null
        : (details) =>
              showWowContextMenu(context, details.globalPosition, entries),
    child: child,
  );
}
