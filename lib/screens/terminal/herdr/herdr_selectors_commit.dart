import '../../../services/backend/domain/multiplexer_pane.dart';
import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/herdr/herdr_to_domain.dart';
import '../../../services/tmux/commands/layout.dart';
import 'herdr_sync.dart';
import 'herdr_types.dart';

/// 选择器的选择提交与 indicator 更新（C3/C4 的 commit 侧）。
///
/// 全部通过 [HerdrHost.switchTarget]（切换提交的唯一入口，T6）确认，
/// 并在显示最终确定后（switch 提交后）调用 [HerdrHost.setIndicatorData]
/// （CRITICAL-1：在 switch 之前调用会拿到旧值变成 stale）。
class HerdrSelectorCommitter {
  HerdrSelectorCommitter(this._host, this._sync, this._actions);

  final HerdrHost _host;
  final HerdrSyncFlow _sync;
  final HerdrDialogActions _actions;

  /// 选择 workspace（相当于 Select Session）。
  void selectWorkspace(
    List<MultiplexerSession> sessions,
    MultiplexerSession workspace,
  ) {
    final target = _sync.resolveWorkspaceTarget(sessions, workspace);
    if (target == null) return;
    _host.switchTarget(
      target.paneId,
      workspaceLabel: workspace.name,
      workspaceId: target.workspaceId,
      tabId: target.tabId,
      tabLabel: target.tabLabel,
    );
    _host.setIndicatorData(sessions);
  }

  /// 选择 tab（相当于 Select Window）：切换到该 tab 的焦点 pane。
  void selectTab(
    List<MultiplexerSession> sessions,
    MultiplexerSession workspace,
    MultiplexerWindow tab,
  ) {
    final pane =
        tab.panes.where((p) => p.active).firstOrNull ?? tab.panes.firstOrNull;
    if (pane == null) return;
    final target = _sync.resolvedTargetOf(sessions, pane);
    _host.switchTarget(
      target.paneId,
      workspaceLabel: workspace.name,
      workspaceId: target.workspaceId,
      tabId: target.tabId,
      tabLabel: target.tabLabel,
    );
    _host.setIndicatorData(sessions);
  }

  /// 选择 pane（相当于 Select Pane）。
  void selectPane(
    List<MultiplexerSession> sessions,
    MultiplexerSession workspace,
    MultiplexerPane pane,
  ) {
    final target = _sync.resolvedTargetOf(sessions, pane);
    _host.switchTarget(
      target.paneId,
      workspaceLabel: workspace.name,
      workspaceId: target.workspaceId,
      tabId: target.tabId,
      tabLabel: target.tabLabel,
    );
    _host.setIndicatorData(sessions);
  }

  /// 点击预览内容：能定位到 pane 时就选中它（T10）。
  void selectOrSplitPane(List<MultiplexerSession> sessions, String paneId) {
    final pane = _sync.findPane(sessions, paneId);
    if (pane == null) return;
    final workspace = _sync.findWorkspace(sessions, _host.display);
    if (workspace == null) return;
    selectPane(sessions, workspace, pane);
  }

  /// 定位当前显示的 workspace / tab（T4）。
  MultiplexerSession? findWorkspace(List<MultiplexerSession> sessions) =>
      _sync.findWorkspace(sessions, _host.display);

  MultiplexerWindow? findWindow(
    List<MultiplexerSession> sessions,
    HerdrDisplayData? display,
  ) => _sync.findWindow(findWorkspace(sessions), display);

  // ---- 启动对话框（委托给 resize、crud 流程） ----

  void showResizePaneChooser(
    List<MultiplexerSession> sessions,
    MultiplexerWindow window,
  ) => _actions.showResizePaneChooser(sessions, window);

  void showResizeTerminal() => _actions.showResizeTerminal();

  void showCreateTabDialog(MultiplexerSession workspace) =>
      _actions.showCreateTabDialog(workspace);

  void showRenameTabDialog(
    MultiplexerSession workspace,
    MultiplexerWindow tab,
  ) => _actions.showRenameTabDialog(workspace, tab);

  void confirmAndCloseTab({
    required MultiplexerSession workspace,
    required MultiplexerWindow tab,
    required bool isLastTab,
  }) => _actions.confirmCloseTab(
    workspace: workspace,
    tab: tab,
    isLastTab: isLastTab,
  );

  void confirmAndKillPane({
    required String paneId,
    required String paneTitle,
    required bool isLastPane,
    required bool isLastTab,
  }) => _actions.confirmKillPane(
    paneId: paneId,
    paneTitle: paneTitle,
    isLastPane: isLastPane,
    isLastTab: isLastTab,
  );

  void splitPaneAt(String paneId, SplitDirection direction) =>
      _actions.splitPane(paneId, direction);

  // ---- indicator（CRITICAL-1、🤝#3：不新增定时器） ----

  /// 由轮询驱动的 pane indicator 重新设置。
  /// 获取失败静默跳过。await 期间发生切换或重新解析时丢弃结果。
  Future<void> refreshIndicatorFromCache() async {
    if (_host.backendKind != MultiplexerBackendKind.herdr) return;
    final cache = _host.snapshotCache;
    if (cache == null) return;
    final identity = _host.captureIdentity();
    try {
      final snapshot = await cache.get();
      if (_host.isDisposed) return;
      if (!_host.isCurrentIdentity(identity)) return;
      _host.setIndicatorData(snapshot.toDomainSessions());
    } catch (_) {
      // 获取失败交给既有的 poll 错误处理（这里不弹 SnackBar 等）。
    }
  }
}
