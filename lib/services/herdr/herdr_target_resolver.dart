// inventory: HERDR-RESOLVER-000
/// 从 herdr 快照解析出显示目标 pane ID 的纯函数。
///
/// 把决策层（决定显示哪个 pane）从画面逻辑中分离出来，
/// 以便单独测试。同步纯函数，不抛异常。
/// 优先级顺序迁移自既有的 `_resolveHerdrPaneId`（terminal_screen.dart）。
library;

import 'herdr_models.dart';

// inventory: HERDR-RESOLVER-001
/// 快照 + 请求 → 解析显示目标 pane ID。
///
/// 優先順:
/// 1. 按 [paneIds] 顺序取第一个存在于快照中的 pane ID
/// 2. 确定 workspace：
///    - 若指定了 [workspaceId] 且存在，则采用它
///    - 否则按 [workspaceLabel]（label 一致 → id 一致）采用
///    - 仍没有则取首个 workspace
/// 3. 确定 tab（workspace 下）：
///    - 若指定了 [tabId] 且存在，则采用它
///    - 否则取 workspace 的焦点 tab → 首个 tab
/// 4. 目标 tab 内：焦点 pane → 首个 pane
/// 5. workspace 内回退：焦点 pane → 首个 pane
/// 6. 全局回退：snapshot.focusedPaneId → 首个 pane
/// 7. 都为空则返回 null
class HerdrTargetResolver {
  HerdrTargetResolver._();

  /// 从 [snapshot] 解析显示目标的 pane ID（没有则为 null）。
  static String? resolve(
    HerdrSnapshot snapshot, {
    Iterable<String> paneIds = const [],
    String? workspaceId,
    String? tabId,
    String? workspaceLabel,
  }) {
    // 1. 直接指定 pane（相当于 initialPaneId / lastPaneId，按顺序优先）
    for (final id in paneIds) {
      if (_containsPane(snapshot, id)) return id;
    }

    final workspaces = snapshot.workspaces;
    if (workspaces.isEmpty) return null;

    // 2. workspace 決定
    final HerdrWorkspace? workspace;
    if (workspaceId != null) {
      workspace = workspaces.where((w) => w.id == workspaceId).firstOrNull;
    } else if (workspaceLabel != null && workspaceLabel.isNotEmpty) {
      // label 一致 → id 一致（原有逻辑：label 为空时把 id 当作 name 比较）
      workspace =
          workspaces.where((w) => w.label == workspaceLabel).firstOrNull ??
          workspaces.where((w) => w.id == workspaceLabel).firstOrNull;
    } else {
      workspace = null;
    }
    final targetWorkspace = workspace ?? workspaces.firstOrNull;
    if (targetWorkspace == null) return null;

    // 3. tab 決定
    final tabs = snapshot.tabsFor(targetWorkspace);
    final HerdrTab? targetTab;
    if (tabId != null) {
      targetTab = tabs.where((t) => t.id == tabId).firstOrNull;
    } else {
      targetTab = tabs.where((t) => t.focused).firstOrNull ?? tabs.firstOrNull;
    }

    // 4. 目标 tab 内的 pane
    if (targetTab != null) {
      final panes = snapshot.panesFor(targetTab);
      final focused = panes.where((p) => p.focused).firstOrNull;
      if (focused != null) return focused.id;
      if (panes.isNotEmpty) return panes.first.id;
    }

    // 5. workspace 内回退（tab 无法解析或 tab 内为空时）
    final workspacePanes = snapshot.panes.where(
      (p) => p.workspaceId == targetWorkspace.id,
    );
    final workspaceFocused = workspacePanes.where((p) => p.focused).firstOrNull;
    if (workspaceFocused != null) return workspaceFocused.id;
    final firstWorkspacePane = workspacePanes.firstOrNull;
    if (firstWorkspacePane != null) return firstWorkspacePane.id;

    // 6. 全局回退
    if (snapshot.focusedPaneId != null &&
        _containsPane(snapshot, snapshot.focusedPaneId!)) {
      return snapshot.focusedPaneId;
    }
    return snapshot.panes.isEmpty ? null : snapshot.panes.first.id;
  }

  static bool _containsPane(HerdrSnapshot snapshot, String paneId) =>
      snapshot.panes.any((p) => p.id == paneId);
}
