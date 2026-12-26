import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../settings/settings_screen.dart';
import '../../theme/design_colors.dart';
import '../../l10n/l10n_ext.dart';
import 'widgets/ansi_terminal_model.dart';

/// 终端选项菜单（BottomSheet 底部弹窗）。
///
/// 模式切换（Normal / Scroll Send / Select，互斥单选·D9）、缩放
/// 提供重置、跳转设置、断开连接等操作按钮。数据和回调
/// 全部由调用方（root State）注入，本类只负责展示与触发回调
/// 负责处理。弹窗关闭后调用 [onSheetClosed]（`_scrollToBottomKey`
/// 重新显示等场景）。
class TerminalMenu {
  TerminalMenu._();

  /// 模式切换（Normal / Scroll Send / Select 三选一、互斥单选·D9）。
  ///
  /// Switch 无法表达 3 种模式故弃用（RadioListTile 自 Flutter
  /// 3.32+ 已弃用因此不用）。选中模式使用 warning 色加粗
  /// + check 图标高亮显示。
  static Future<void> show({
    required BuildContext context,
    required TerminalMode mode,
    required bool isZoomed,
    required double effectiveZoom,
    required VoidCallback onExitToNormalMode,
    required VoidCallback onEnterScrollSendMode,
    required VoidCallback onEnterSelectMode,
    required VoidCallback onResetZoom,
    required VoidCallback onOpenSettings,
    required VoidCallback onDisconnect,
    required VoidCallback onSheetClosed,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final menuBgColor = isDark
        ? DesignColors.surfaceDark
        : DesignColors.surfaceLight;
    final textColor = isDark ? Colors.white : Colors.black87;
    // 副标题与选中态文字色需满足 WCAG AA 4.5:1（原 white38/black38、warning 浅底对比度不足）
    final mutedTextColor = isDark
        ? DesignColors.textSecondary
        : DesignColors.textSecondaryLight;
    final selectedAccentColor = isDark
        ? DesignColors.warning
        : DesignColors.secondaryTextLight;
    final accentColor = isDark
        ? DesignColors.primary
        : DesignColors.primaryLight;
    final errorColor = isDark
        ? DesignColors.error
        : DesignColors.errorTextLight;
    final inactiveIconColor = isDark ? Colors.white60 : Colors.black45;

    Widget modeTile({
      required IconData icon,
      required String label,
      required String subtitle,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return ListTile(
        leading: Icon(
          icon,
          color: selected ? selectedAccentColor : inactiveIconColor,
        ),
        title: Text(
          label,
          style: TextStyle(
            color: selected ? selectedAccentColor : textColor,
            fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: mutedTextColor, fontSize: 12),
        ),
        trailing: selected
            ? Icon(Icons.check, size: 18, color: selectedAccentColor)
            : null,
        onTap: onTap,
      );
    }

    return showModalBottomSheet(
      context: context,
      backgroundColor: menuBgColor,
      isDismissible: true,
      enableDrag: true,
      // 菜单项较多，默认的高度上限（屏高的 9/16）会把底部的"断开"裁掉。
      // 放开上限后面板按内容高度显示，并允许滚动以兼容横屏等低高度场景。
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(Icons.tune, color: accentColor),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.termTerminalOptions,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: textColor,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: isDark
                      ? const Color(0xFF2A2B36)
                      : Colors.grey.shade300,
                ),
                // 模式切换（三选一、互斥单选·D9，modeTile 在上文定义）
                modeTile(
                  icon: Icons.keyboard,
                  label: context.l10n.termNormalMode,
                  subtitle: context.l10n.termNormalModeSubtitle,
                  selected: mode == TerminalMode.normal,
                  onTap: () {
                    onExitToNormalMode();
                    Navigator.pop(context);
                  },
                ),
                modeTile(
                  // inventory: TERM-SCROLL-008
                  icon: Icons.swipe_up,
                  label: context.l10n.termScrollSendMode,
                  subtitle: context.l10n.termScrollSendModeSubtitle,
                  selected: mode == TerminalMode.scrollSend,
                  onTap: () {
                    onEnterScrollSendMode();
                    Navigator.pop(context);
                  },
                ),
                modeTile(
                  icon: Icons.unfold_more,
                  label: context.l10n.termSelectMode,
                  subtitle: context.l10n.termSelectModeSubtitle,
                  selected: mode == TerminalMode.select,
                  onTap: () {
                    onEnterSelectMode();
                    Navigator.pop(context);
                  },
                ),
                // 重置缩放比例
                ListTile(
                  leading: Icon(
                    Icons.zoom_out_map,
                    color: isZoomed ? selectedAccentColor : inactiveIconColor,
                  ),
                  title: Text(
                    context.l10n.termResetZoom,
                    style: TextStyle(
                      color: isZoomed ? textColor : mutedTextColor,
                    ),
                  ),
                  subtitle: Text(
                    isZoomed
                        ? context.l10n.termCurrentZoom(
                            (effectiveZoom * 100).round(),
                          )
                        : context.l10n.termPinchToZoom,
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  enabled: isZoomed,
                  onTap: isZoomed
                      ? () {
                          onResetZoom();
                          Navigator.pop(context);
                        }
                      : null,
                ),
                Divider(
                  height: 1,
                  color: isDark
                      ? const Color(0xFF2A2B36)
                      : Colors.grey.shade300,
                ),
                // 前往设置页面
                ListTile(
                  leading: Icon(Icons.settings, color: inactiveIconColor),
                  title: Text(
                    context.l10n.termSettings,
                    style: TextStyle(color: textColor),
                  ),
                  subtitle: Text(
                    context.l10n.termSettingsSubtitle,
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const SettingsScreen(),
                      ),
                    );
                  },
                ),
                Divider(
                  height: 1,
                  color: isDark
                      ? const Color(0xFF2A2B36)
                      : Colors.grey.shade300,
                ),
                // 手势说明：关掉菜单后弹对话框
                ListTile(
                  leading: Icon(Icons.gesture, color: inactiveIconColor),
                  title: Text(
                    context.l10n.termGestureGuide,
                    style: TextStyle(color: textColor),
                  ),
                  onTap: () {
                    // 先取好文案：菜单弹出后它的 context 会随之销毁。
                    final l10n = context.l10n;
                    Navigator.pop(context);
                    showDialog<void>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(l10n.termGestureGuide),
                        content: SingleChildScrollView(
                          child: Text(l10n.termGestureGuideBody),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            child: Text(l10n.termClose),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                Divider(
                  height: 1,
                  color: isDark
                      ? const Color(0xFF2A2B36)
                      : Colors.grey.shade300,
                ),
                // 断开连接按钮
                ListTile(
                  leading: Icon(Icons.power_settings_new, color: errorColor),
                  title: Text(
                    context.l10n.termDisconnect,
                    style: TextStyle(
                      color: errorColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    context.l10n.termCloseSshConnection,
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    // inventory: TERM-DIALOG-011
                    onDisconnect();
                  },
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        );
      },
    ).then((_) {
      onSheetClosed();
    });
  }
}
