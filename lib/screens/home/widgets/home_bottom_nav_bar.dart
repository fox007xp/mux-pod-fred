import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';

/// 主页画面的底部导航栏。
///
/// home 画面内部专用的展示组件。标签页状态从外部（[currentTab] / [onSelectTab]）
/// 接收，自己不持有（状态所有权属于中立的
/// `lib/navigation/current_tab_provider.dart` 中的 [CurrentTabNotifier]）。
class HomeBottomNavBar extends StatelessWidget {
  const HomeBottomNavBar({
    super.key,
    required this.currentTab,
    required this.onSelectTab,
  });

  /// 当前标签页索引（0=Servers, 1=Keys, 2=Dashboard, 3=Notify, 4=Settings）。
  final int currentTab;

  /// 选中标签页时的回调（由父级写入标签页状态）。
  final ValueChanged<int> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? DesignColors.backgroundDark.withValues(alpha: 0.9)
            : DesignColors.footerBackgroundLight.withValues(alpha: 0.95),
        border: Border(
          top: BorderSide(
            color: isDark ? DesignColors.surfaceDark : DesignColors.borderLight,
          ),
        ),
      ),
      child: SafeArea(
        child: SizedBox(
          height: 72,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 普通导航项（5 个等宽排列）
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Servers（最左）
                  _buildNavItem(
                    context,
                    index: 0,
                    icon: Icons.dns,
                    label: context.l10n.homeServers,
                    isSelected: currentTab == 0,
                  ),
                  // Keys（靠左）
                  _buildNavItem(
                    context,
                    index: 1,
                    icon: Icons.key,
                    label: context.l10n.homeKeys,
                    isSelected: currentTab == 1,
                  ),
                  // 中间占位（Dashboard 按钮的位置）
                  const SizedBox(width: 64),
                  // Notify（靠右）
                  _buildNavItem(
                    context,
                    index: 3,
                    icon: Icons.notifications_outlined,
                    label: context.l10n.homeNotify,
                    isSelected: currentTab == 3,
                  ),
                  // Settings（最右）
                  _buildNavItem(
                    context,
                    index: 4,
                    icon: Icons.settings,
                    label: context.l10n.homeSettings,
                    isSelected: currentTab == 4,
                  ),
                ],
              ),
              // Dashboard（居中、向外突出的大按钮）
              Positioned(
                left: 0,
                right: 0,
                bottom: 8,
                child: Center(
                  child: _buildCenterButton(
                    context,
                    isSelected: currentTab == 2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 居中的 Dashboard 按钮（向外突出）
  Widget _buildCenterButton(BuildContext context, {required bool isSelected}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: () => onSelectTab(2),
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: isSelected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    DesignColors.primary,
                    DesignColors.primary.withValues(alpha: 0.8),
                  ],
                )
              : null,
          color: isSelected
              ? null
              : (isDark ? DesignColors.surfaceDark : DesignColors.surfaceLight),
          border: Border.all(
            color: isSelected
                ? DesignColors.primary
                : (isDark ? DesignColors.borderDark : DesignColors.borderLight),
            width: 3,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? DesignColors.primary.withValues(alpha: 0.5)
                  : Colors.black.withValues(alpha: isDark ? 0.4 : 0.2),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Icon(
          Icons.terminal,
          size: 36,
          color: isSelected
              ? Colors.black
              : (isDark
                    ? DesignColors.textSecondary
                    : DesignColors.textSecondaryLight),
        ),
      ),
    );
  }

  Widget _buildNavItem(
    BuildContext context, {
    required int index,
    required IconData icon,
    required String label,
    required bool isSelected,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeColor = Theme.of(context).colorScheme.primary;
    final inactiveColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    return GestureDetector(
      onTap: () => onSelectTab(index),
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 56,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // 激活态指示器
              if (isSelected)
                Container(
                  width: 24,
                  height: 2,
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: activeColor,
                    borderRadius: BorderRadius.circular(1),
                    boxShadow: [
                      BoxShadow(
                        color: activeColor.withValues(alpha: 0.5),
                        blurRadius: 8,
                        spreadRadius: 0,
                      ),
                    ],
                  ),
                )
              else
                const SizedBox(height: 8),
              Icon(
                icon,
                size: 22,
                color: isSelected ? activeColor : inactiveColor,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                  color: isSelected ? activeColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
