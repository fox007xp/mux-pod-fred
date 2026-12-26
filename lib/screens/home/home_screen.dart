import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../navigation/current_tab_provider.dart';
import '../connections/connections_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../keys/keys_screen.dart';
import '../notifications/notification_panes_screen.dart';
import '../settings/settings_screen.dart';

import 'widgets/home_bottom_nav_bar.dart';

/// 主页画面（带 Bottom Navigation）。
///
/// 标签页顺序: Servers | Keys | [Dashboard] | Notify | Settings。
/// 标签页状态交给中立模块 `lib/navigation/current_tab_provider.dart`、
/// 底部导航的显示交给 [HomeBottomNavBar]（只接收 props 的纯展示组件）
/// 的组合根（不持有画面的状态与 UI 细节）。
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  /// 启动时的默认标签页（与 CurrentTabNotifier.build 的初始值保持一致）。
  static const int _initialTabIndex = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTab = ref.watch(currentTabProvider);
    final isInitialTab = currentTab == _initialTabIndex;

    return PopScope(
      // 在非起始标签页按系统返回键时，不退出应用，而是回到起始的 Dashboard。
      canPop: isInitialTab,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        ref.read(currentTabProvider.notifier).setTab(_initialTabIndex);
      },
      child: Scaffold(
        body: IndexedStack(
          index: currentTab,
          children: const [
            ConnectionsScreen(), // 0: Servers
            KeysScreen(), // 1: Keys
            DashboardScreen(), // 2: Dashboard（中央）
            NotificationPanesScreen(), // 3: Alerts
            SettingsScreen(), // 4: Settings
          ],
        ),
        bottomNavigationBar: HomeBottomNavBar(
          currentTab: currentTab,
          onSelectTab: (index) =>
              ref.read(currentTabProvider.notifier).setTab(index),
        ),
      ),
    );
  }
}
