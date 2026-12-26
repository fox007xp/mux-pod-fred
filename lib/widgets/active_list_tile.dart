import 'package:flutter/material.dart';

/// 用左侧色条表示激活状态的通用 ListTile
///
/// 为会话/窗口/窗格列表提供统一的高亮激活样式。
/// - 选中激活时：左端显示 primary 色条 + 标题加粗 + primary 色
/// - 非激活时：无色条 + 普通文本
class ActiveListTile extends StatelessWidget {
  final bool isActive;
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool showLeftBar;
  final Color? leftBarColor;
  final double leftBarWidth;

  const ActiveListTile({
    super.key,
    required this.isActive,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.showLeftBar = true,
    this.leftBarColor,
    this.leftBarWidth = 3,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final barColor = leftBarColor ?? colorScheme.primary;

    return Container(
      decoration: isActive && showLeftBar
          ? BoxDecoration(
              border: Border(
                left: BorderSide(color: barColor, width: leftBarWidth),
              ),
            )
          : null,
      child: ListTile(
        leading: leading,
        title: Text(
          title,
          style: TextStyle(
            color: isActive ? colorScheme.primary : colorScheme.onSurface,
            fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        subtitle: subtitle != null
            ? Text(
                subtitle!,
                style: TextStyle(
                  color: colorScheme.onSurface.withValues(alpha: 0.38),
                ),
              )
            : null,
        trailing: trailing,
        onTap: onTap,
        onLongPress: onLongPress,
      ),
    );
  }

  /// 根据激活状态返回对应图标颜色的辅助函数
  static Color iconColor(BuildContext context, {required bool isActive}) {
    final colorScheme = Theme.of(context).colorScheme;
    return isActive
        ? colorScheme.primary
        : colorScheme.onSurface.withValues(alpha: 0.6);
  }
}
