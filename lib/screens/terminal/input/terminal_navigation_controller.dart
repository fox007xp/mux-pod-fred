import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../services/tmux/pane_navigator.dart' show SwipeDirection;
import 'terminal_input_ports.dart'
    show TerminalInputCapabilities, TerminalNavigationPort;

/// 双指滑动的分发与 `navigableDirections` 计算（V5）。
///
/// 原 root 中的（`_handleTwoFingerSwipe` / `_getNavigableDirections`）tmux / herdr
/// 分支通过 [TerminalNavigationPort] 保留。herdr 特有的编号解析
/// （`pane focus --direction` / 布局矩形相邻判断）由 port 实现侧
/// （herdr navigation API）完成。自身不持有状态（纯分发器）。
class TerminalNavigationController {
  TerminalNavigationController({
    required this.ref,
    required this.caps,
    required this.nav,
  });

  final WidgetRef ref;
  final TerminalInputCapabilities caps;
  final TerminalNavigationPort nav;

  /// 通过双指滑动切换窗格（TERM-NAV-003）。
  void handleTwoFingerSwipe(SwipeDirection direction) {
    // 不支持方向聚焦时不发送（R3：herdr 下不读取 tmuxProvider）。
    if (!caps.canFocusDirection) return;
    if (nav.isHerdr) {
      // ignore: unawaited_futures
      nav.focusPaneDirection(direction);
      return;
    }
    final settings = ref.read(settingsProvider);
    // ignore: unawaited_futures
    nav.selectAdjacentPane(direction, invert: settings.invertPaneNavigation);
  }

  /// 从当前窗格可导航的方向（TERM-NAV-007）。
  Map<SwipeDirection, bool>? navigableDirections() {
    if (!caps.canFocusDirection) return null;
    final settings = ref.read(settingsProvider);
    return nav.navigableDirections(invert: settings.invertPaneNavigation);
  }
}
