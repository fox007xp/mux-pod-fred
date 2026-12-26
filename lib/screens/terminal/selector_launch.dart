import 'package:flutter/material.dart';

import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/multiplexer_pane.dart';
import '../../services/backend/domain/multiplexer_window.dart';
import '../../services/tmux/commands/layout.dart';
import '../../services/tmux/tmux_to_domain.dart';
import '../../services/tmux/tmux_models.dart';
import '../../widgets/dialogs/pane_chooser_dialog.dart';
import '../../widgets/multiplexer_tiles.dart';
import '../../l10n/l10n_ext.dart';
import 'pane_layout_painter.dart';
import 'pane_layout_visualizer.dart';
import 'resize_window_chooser_dialog.dart';
import 'selector_sheet.dart';
import 'tmux_pane_label.dart';

/// 选择器启动器委托给会话层执行的 mutation 操作集合。
///
/// 汇总 tmux 选择器（Session / Window / Pane）以及调整大小与分屏启动所需的
/// 回调与能力标志。herdr 侧仅使用 herdr 选择器启动涉及的
/// 本文件 [showMultiplexerSheet] / [closeSelectorThen]，
/// 不使用本类中专属于 tmux 的成员。
class SelectorLaunchActions {
  /// 负责当前位置信息（H-1）的 [SelectorContext]。
  final SelectorContext? Function() contextOf;

  /// 会话选择完成回调（先关闭弹层再执行）。
  final void Function(String sessionName) onSelectSession;

  /// 窗口选择完成回调（先关闭弹层再执行）。
  final void Function(String sessionName, int windowIndex) onSelectWindow;

  /// 窗格选择完成回调（先关闭弹层再执行）。
  final void Function(String paneId) onSelectPane;

  /// 分屏请求（来自可视化布局图或磁贴 split）。
  final void Function(String paneId, SplitDirection direction) onSplitPane;

  /// 窗格调整大小（使用 `PaneChooserDialog` 选中的 pane）。
  final void Function(TmuxPane pane) onResizePane;

  /// 窗口调整大小（使用 `ResizeWindowChooserDialog` 选中的 window）。
  final void Function(TmuxWindow window) onResizeWindow;

  /// 关闭窗口确认（经 `onClose` 调用）。
  final void Function({
    required String sessionName,
    required int windowIndex,
    required String windowName,
    required bool isLastWindow,
  })
  onConfirmKillWindow;

  /// 关闭窗格确认（经 `onClose` 或长按调用）。
  final void Function({
    required String paneId,
    required String paneTitle,
    required bool isLastPane,
    required bool isLastWindow,
  })
  onConfirmKillPane;

  /// 重命名窗口对话框（经 `onRename` 调用）。
  final void Function(TmuxSession session, TmuxWindow window) onRenameWindow;

  /// 新建窗口（`onCreateWindow`，经 headerAction 调用）。
  final void Function(TmuxSession session) onCreateWindow;

  // 能力开关（T4：拆分 `_can` 标志）。
  final bool canTabCrud;
  final bool canResize;
  final bool canRename;
  final bool canClose;
  final bool canSplitPane;

  /// 根 State 存活检查（`mounted && !_isDisposed`）。
  final bool Function() isSafe;

  /// 弹层/对话框关闭后的收尾（如 `_scrollToBottomKey.show` 等）。
  final VoidCallback onSheetClosed;

  const SelectorLaunchActions({
    required this.contextOf,
    required this.onSelectSession,
    required this.onSelectWindow,
    required this.onSelectPane,
    required this.onSplitPane,
    required this.onResizePane,
    required this.onResizeWindow,
    required this.onConfirmKillWindow,
    required this.onConfirmKillPane,
    required this.onRenameWindow,
    required this.onCreateWindow,
    required this.canTabCrud,
    required this.canResize,
    required this.canRename,
    required this.canClose,
    required this.canSplitPane,
    required this.isSafe,
    required this.onSheetClosed,
  });
}

/// 打开通用单层选择器弹窗（[MultiplexerSelectorSheet]）的辅助函数。
///
/// 将调用方构建的 [children]（磁贴，onTap 为「pop → 回调」）与
/// [headerActions]（mutation 按钮）作为单层弹窗展示。
/// [top] 是显示在列表顶部的 widget。弹窗关闭后调用
/// [onSheetClosed]（与原有三级选择器相同的生命周期）。
///
/// 指定 [asyncContent] 时，**立即打开弹窗并显示加载中**，
/// 异步获取完成后展示列表（针对 bug3 的根本修复）。指定 [retry] 时，
/// 获取失败时显示重试（Retry）按钮。
Future<void> showMultiplexerSheet({
  required BuildContext context,
  required String title,
  required IconData icon,
  Widget? top,
  bool topExpected = false,
  List<Widget> children = const [],
  List<Widget> headerActions = const [],
  Future<SelectorContent> Function()? asyncContent,
  VoidCallback? retry,
  VoidCallback? onSheetClosed,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: MultiplexerSelectorSheet(
          title: title,
          icon: icon,
          top: top,
          topExpected: topExpected,
          headerActions: headerActions,
          asyncContent: asyncContent,
          retry: retry,
          children: children,
        ),
      );
    },
  ).then((_) => onSheetClosed?.call());
}

/// 先关闭选择器弹窗，再启动 mutation 操作。
///
/// 保持原有选择器的「pop → 等待 200ms → 回调」顺序（确保对话框
/// 显示前弹窗已开始退场动画）。仅当等待后根 State 仍存活时执行 [action]。
/// （即 root State 仍存活）时才执行 [action]。
void closeSelectorThen(
  BuildContext context,
  bool Function() isSafe,
  VoidCallback action,
) {
  Navigator.pop(context);
  Future<void>.delayed(const Duration(milliseconds: 200), () {
    if (isSafe()) action();
  });
}

/// tmux 路径的轻量适配器：将 [TmuxState] 的活动窗口转换为通用领域模型
/// [MultiplexerPane] 列表并传给通用选择器容器。
///
/// 活动窗口为 null 时传入空列表（LOW-1：由容器侧
/// 的窗格数量守卫隐藏）。点击事件交由 tmux 选择器处理。
Widget buildTmuxPaneIndicator(
  SelectorLaunchActions actions,
  TmuxState tmuxState, {
  required VoidCallback onTap,
}) {
  final window = tmuxState.activeWindow;
  final panes = window?.toDomain().panes ?? const <MultiplexerPane>[];
  return PaneIndicatorShell(
    panes: panes,
    activePaneId: tmuxState.activePaneId,
    onTap: onTap,
  );
}

/// 构建 tmux 窗格布局可视化组件（T2 / Q3，基于 domain 模型）。
///
/// 根据通用领域模型 [MultiplexerWindow]（含几何信息）返回
/// [PaneLayoutVisualizer]。[activePaneId] 由调用方显式传入。
/// 不可分屏（[actions.canSplitPane] == false）时禁用分屏，仅允许
/// 选择（H-4）。
Widget? buildPaneLayoutVisualizer(
  MultiplexerWindow window,
  String? activePaneId,
  void Function(String paneId) onPaneSelected,
  void Function(String paneId, SplitDirection direction)? onSplitRequested,
) {
  return PaneLayoutVisualizer(
    panes: window.panes,
    activePaneId: activePaneId,
    onPaneSelected: onPaneSelected,
    onSplitRequested: onSplitRequested,
  );
}

/// 显示会话选择弹窗（选中即关闭，保持原 tmux 行为）。
///
/// 点击的会话通过 [SelectorLaunchActions.onSelectSession] 立即确认
/// 并关闭弹窗。
void showSessionSelectorTap(
  BuildContext context,
  SelectorLaunchActions actions,
  TmuxState tmuxState,
) {
  final sessions = tmuxState.sessions.map((s) => s.toDomain()).toList();
  final current = actions.contextOf();
  showMultiplexerSheet(
    context: context,
    title: context.l10n.termSelectSession,
    icon: Icons.folder,
    onSheetClosed: actions.onSheetClosed,
    children: [
      for (final session in sessions)
        MultiplexerSessionTile(
          key: ValueKey('mux-sel-session-${session.name}'),
          session: session,
          isActive: isCurrentSession(session, current),
          onTap: () {
            Navigator.pop(context);
            actions.onSelectSession(session.name);
          },
        ),
    ],
  );
}

/// 显示窗口选择弹窗（选中即关闭，保持原 tmux 行为）。
///
/// 以单层列表展示当前活动会话的窗口列表。点击的窗口
/// 通过 [SelectorLaunchActions.onSelectWindow] 立即确认并关闭弹窗。
/// mutation 操作（新建窗口 / 调整大小 / 重命名 / 关闭）仅在具备能力（已连接）
/// 时显示在头部与磁贴上（H-4）。
void showWindowSelectorTap(
  BuildContext context,
  SelectorLaunchActions actions,
  TmuxState tmuxState, {
  required VoidCallback showResizeWindowChooser,
}) {
  final session = tmuxState.activeSession;
  if (session == null) return;
  final domainSession = session.toDomain();
  final current = actions.contextOf();
  final primary = Theme.of(context).colorScheme.primary;
  showMultiplexerSheet(
    context: context,
    title: context.l10n.termSelectWindow,
    icon: Icons.tab,
    onSheetClosed: actions.onSheetClosed,
    headerActions: [
      if (actions.canResize)
        IconButton(
          icon: Icon(Icons.open_in_full, color: primary),
          tooltip: context.l10n.termResizeWindow,
          onPressed: () => closeSelectorThen(
            context,
            actions.isSafe,
            showResizeWindowChooser,
          ),
        ),
      if (actions.canTabCrud)
        IconButton(
          icon: Icon(Icons.add, color: primary),
          tooltip: context.l10n.termNewWindow,
          onPressed: () => closeSelectorThen(
            context,
            actions.isSafe,
            () => actions.onCreateWindow(session),
          ),
        ),
    ],
    children: [
      for (final window in domainSession.windows)
        MultiplexerWindowTile(
          key: ValueKey('mux-sel-window-${window.id ?? window.index}'),
          window: window,
          isActive: isCurrentWindow(window, current),
          onTap: () {
            Navigator.pop(context);
            actions.onSelectWindow(session.name, window.index);
          },
          onRename: actions.canRename
              ? () => closeSelectorThen(context, actions.isSafe, () {
                  final tmuxWindow = tmuxWindowOf(session, window);
                  if (tmuxWindow != null) {
                    // inventory: TERM-CRUD-009
                    actions.onRenameWindow(session, tmuxWindow);
                  }
                })
              : null,
          onResize: actions.canResize
              ? () => closeSelectorThen(
                  context,
                  actions.isSafe,
                  showResizeWindowChooser,
                )
              : null,
          onClose: actions.canClose
              ? () => closeSelectorThen(context, actions.isSafe, () {
                  // inventory: TERM-CRUD-007
                  actions.onConfirmKillWindow(
                    sessionName: session.name,
                    windowIndex: window.index,
                    windowName: window.name,
                    isLastWindow: session.windows.length == 1,
                  );
                })
              : null,
        ),
    ],
  );
}

/// 显示窗格选择弹窗（选中即关闭，保持原 tmux 行为）。
///
/// 以单层列表展示当前活动窗口的窗格列表。点击的窗格通过
/// [SelectorLaunchActions.onSelectPane] 立即确认并关闭弹窗。
/// 将窗格的图形化布局（[PaneLayoutVisualizer]）显示在列表顶部，
/// 分屏走 [SelectorLaunchActions.onSplitPane]，调整大小进入
/// [showResizePaneChooser]（T2）。
void showPaneSelectorTap(
  BuildContext context,
  SelectorLaunchActions actions,
  TmuxState tmuxState, {
  required VoidCallback showResizePaneChooser,
}) {
  final session = tmuxState.activeSession;
  final window = tmuxState.activeWindow;
  if (session == null || window == null) return;
  final domainWindow = window.toDomain();
  final current = actions.contextOf();
  final primary = Theme.of(context).colorScheme.primary;
  showMultiplexerSheet(
    context: context,
    title: context.l10n.termSelectPane,
    icon: Icons.terminal,
    onSheetClosed: actions.onSheetClosed,
    top: buildPaneLayoutVisualizer(
      domainWindow,
      tmuxState.activePaneId,
      (paneId) {
        Navigator.pop(context);
        actions.onSelectPane(paneId);
      },
      actions.canSplitPane
          ? (paneId, direction) {
              Navigator.pop(context);
              actions.onSplitPane(paneId, direction);
            }
          : null,
    ),
    headerActions: [
      if (actions.canResize)
        IconButton(
          icon: Icon(Icons.open_in_full, color: primary),
          tooltip: context.l10n.termResizePane,
          onPressed: () =>
              closeSelectorThen(context, actions.isSafe, showResizePaneChooser),
        ),
    ],
    children: [
      for (final pane in domainWindow.panes)
        MultiplexerPaneTile(
          key: ValueKey('mux-sel-pane-${pane.id}'),
          pane: pane,
          paneTitle: tmuxPaneLabelFor(tmuxState, pane.id, context.l10n),
          subtitle: tmuxPaneSubtitleFor(tmuxState, pane),
          isActive: isCurrentPane(pane, current),
          onTap: () {
            Navigator.pop(context);
            actions.onSelectPane(pane.id);
          },
          onLongPress: actions.canClose
              ? () => closeSelectorThen(context, actions.isSafe, () {
                  // inventory: TERM-CRUD-004
                  actions.onConfirmKillPane(
                    paneId: pane.id,
                    paneTitle: tmuxPaneLabelFor(
                      tmuxState,
                      pane.id,
                      context.l10n,
                    ),
                    isLastPane: window.panes.length == 1,
                    isLastWindow: session.windows.length == 1,
                  );
                })
              : null,
          onResize: actions.canResize
              ? () => closeSelectorThen(
                  context,
                  actions.isSafe,
                  showResizePaneChooser,
                )
              : null,
          onClose: actions.canClose
              ? () => closeSelectorThen(context, actions.isSafe, () {
                  // inventory: TERM-CRUD-004
                  actions.onConfirmKillPane(
                    paneId: pane.id,
                    paneTitle: tmuxPaneLabelFor(
                      tmuxState,
                      pane.id,
                      context.l10n,
                    ),
                    isLastPane: window.panes.length == 1,
                    isLastWindow: session.windows.length == 1,
                  );
                })
              : null,
        ),
    ],
  );
}

/// tmux 调整大小的目标窗格选择弹窗（PaneChooserDialog，基于通用领域模型）。
void showResizePaneChooserTap(
  BuildContext context,
  SelectorLaunchActions actions,
  TmuxState tmuxState,
) {
  final window = tmuxState.activeWindow;
  if (window == null || window.panes.isEmpty) return;

  showDialog(
    context: context,
    builder: (dialogContext) {
      return PaneChooserDialog(
        panes: window.panes.map((p) => p.toDomain()).toList(),
        initialPaneId: tmuxState.activePaneId,
        onResize: (paneId) {
          Navigator.pop(dialogContext);
          // inventory: TERM-RESIZE-004
          final pane = window.panes.where((p) => p.id == paneId).firstOrNull;
          if (pane != null) actions.onResizePane(pane);
        },
      );
    },
  ).then((_) => actions.onSheetClosed());
}

/// 以图形化方式选择要调整大小的目标窗口的对话框。
void showResizeWindowChooserTap(
  BuildContext context,
  SelectorLaunchActions actions,
  TmuxState tmuxState,
) {
  final session = tmuxState.activeSession;
  if (session == null || session.windows.isEmpty) return;

  showDialog(
    context: context,
    builder: (dialogContext) {
      return ResizeWindowChooserDialog(
        windows: session.windows,
        activeWindowIndex: tmuxState.activeWindowIndex,
        onResize: (selectedWindow) {
          Navigator.pop(dialogContext);
          actions.onResizeWindow(selectedWindow);
        },
      );
    },
  ).then((_) => actions.onSheetClosed());
}
