import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/backend/domain/pane_writer.dart';
import 'herdr_selectors_commit.dart';
import 'herdr_sync.dart';
import 'herdr_types.dart';

/// 构建 herdr 的 workspace/tab/pane 选择器面板内容（C3 自身职责）。
///
/// 数据源是 [HerdrSyncFlow.fetchHerdrSessions] 的公共 helper。展示与
/// 关闭（`_closeSelectorThen` 200ms、`mux-sel-*` Key、文案）都
/// 委托给 [HerdrSheetHost]（ui 实现），选择由 [HerdrSelectorCommitter]
/// 通过 [HerdrHost.switchTarget]（切换提交的唯一入口）确认。
class HerdrSelectorPresenter {
  HerdrSelectorPresenter(this._host, this._commit);

  final HerdrHost _host;
  final HerdrSelectorCommitter _commit;

  /// workspace 选择器（相当于 Select Session，选中即关闭，T10 / A6 / T4）。
  ///
  /// Resize 入口（用户要求）：在标题栏提供整个终端的绝对尺寸修改
  /// （相当于 [_resizeTerminal]）。
  void showWorkspaceSelector() {
    if (!_host.isMounted || _host.isDisposed) return;
    if (_host.backendKind != MultiplexerBackendKind.herdr) return;
    _host.sheetHost?.show(
      title: _host.context.l10n.termSelectSession,
      icon: Icons.folder,
      load: () async {
        final l10n = _host.context.l10n;
        final sessions = await _host.fetchHerdrSessions(
          force: false,
          eventLabel: 'selector snapshot',
          isTerminal: false,
        );
        if (sessions == null) throw StateError('Failed to load herdr tree');
        final canResize = _host.can(const PaneCapabilities(resize: true));
        return HerdrSheetContent(
          headerActions: [
            if (canResize)
              HerdrSheetHeaderAction(
                icon: Icons.open_in_full,
                tooltip: l10n.termResizeTerminal,
                onPressed: () => _closeThen(_commit.showResizeTerminal),
              ),
          ],
          tiles: [
            for (final session in sessions)
              HerdrSheetTile(
                key: ValueKey('mux-sel-session-${session.name}'),
                session: session,
                isActive: _isCurrentSession(session),
                onTap: () {
                  Navigator.pop(_host.context);
                  _commit.selectWorkspace(sessions, session);
                },
              ),
          ],
        );
      },
    );
  }

  /// tab 选择器（相当于 Select Window，选中即关闭，T10 / A6 / T4）。
  void showTabSelector() {
    if (!_host.isMounted || _host.isDisposed) return;
    if (_host.backendKind != MultiplexerBackendKind.herdr) return;
    _host.sheetHost?.show(
      title: _host.context.l10n.termSelectWindow,
      icon: Icons.tab,
      load: () async {
        final l10n = _host.context.l10n;
        final sessions = await _host.fetchHerdrSessions(
          force: false,
          eventLabel: 'selector snapshot',
          isTerminal: false,
        );
        if (sessions == null) throw StateError('Failed to load herdr tree');

        final workspace = _commit.findWorkspace(sessions);
        if (workspace == null) throw StateError('No workspace found');

        final canTabCrud = _host.can(const PaneCapabilities(tabCrud: true));
        final canRename = _host.can(const PaneCapabilities(rename: true));
        return HerdrSheetContent(
          headerActions: [
            if (canTabCrud && workspace.id != null)
              HerdrSheetHeaderAction(
                icon: Icons.add,
                tooltip: l10n.termNewTab,
                onPressed: () =>
                    _closeThen(() => _commit.showCreateTabDialog(workspace)),
              ),
          ],
          tiles: [
            for (final window in workspace.windows)
              HerdrSheetTile(
                key: ValueKey('mux-sel-window-${window.id ?? window.index}'),
                window: window,
                isActive: _isCurrentWindow(window),
                onTap: () {
                  Navigator.pop(_host.context);
                  _commit.selectTab(sessions, workspace, window);
                },
                onRename: canRename && window.id != null
                    ? () => _closeThen(
                        () => _commit.showRenameTabDialog(workspace, window),
                      )
                    : null,
                onClose: canTabCrud && window.id != null
                    ? () => _closeThen(
                        () => _commit.confirmAndCloseTab(
                          workspace: workspace,
                          tab: window,
                          isLastTab: workspace.windows.length == 1,
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }

  /// pane 选择器（相当于 Select Pane，选中即关闭，T10 / A6 / T4）。
  void showPaneSelector() {
    if (!_host.isMounted || _host.isDisposed) return;
    if (_host.backendKind != MultiplexerBackendKind.herdr) return;
    _host.sheetHost?.show(
      title: _host.context.l10n.termSelectPane,
      icon: Icons.terminal,
      topExpected: true,
      load: () async {
        final l10n = _host.context.l10n;
        final sessions = await _host.fetchHerdrSessions(
          force: false,
          eventLabel: 'selector snapshot',
          isTerminal: false,
        );
        if (sessions == null) throw StateError('Failed to load herdr tree');

        final display = _host.display;
        final workspace = _commit.findWorkspace(sessions);
        final window = _commit.findWindow(sessions, display);
        if (workspace == null || window == null) {
          throw StateError('No workspace/tab found');
        }

        final canResize = _host.can(const PaneCapabilities(resize: true));
        final canClose = _host.can(const PaneCapabilities(close: true));
        final canSplit = _host.can(const PaneCapabilities(split: true));
        return HerdrSheetContent(
          headerActions: [
            if (canResize)
              HerdrSheetHeaderAction(
                icon: Icons.open_in_full,
                tooltip: l10n.termResizePane,
                onPressed: () => _closeThen(
                  () => _commit.showResizePaneChooser(sessions, window),
                ),
              ),
          ],
          top: HerdrSheetTopData(
            window: window,
            activePaneId: _host.paneId,
            onSelectPane: (paneId) {
              Navigator.pop(_host.context);
              _commit.selectOrSplitPane(sessions, paneId);
            },
            onSplitPane: canSplit
                ? (paneId, direction) {
                    // 与 HEAD 一致：立即关闭面板并立刻发起 split
                    // （不等待 _closeThen 的 200ms，Q-02）。
                    Navigator.pop(_host.context);
                    _commit.splitPaneAt(paneId, direction);
                  }
                : null,
          ),
          tiles: [
            for (final pane in window.panes)
              HerdrSheetTile(
                key: ValueKey('mux-sel-pane-${pane.id}'),
                pane: pane,
                title: herdrPaneLabel(pane, l10n),
                isActive: pane.id == _host.paneId,
                onTap: () {
                  Navigator.pop(_host.context);
                  _commit.selectPane(sessions, workspace, pane);
                },
                onLongPress: canClose
                    ? () => _closeThen(
                        () => _commit.confirmAndKillPane(
                          paneId: pane.id,
                          paneTitle: herdrPaneLabel(pane, l10n),
                          isLastPane: window.panes.length == 1,
                          isLastTab: workspace.windows.length == 1,
                        ),
                      )
                    : null,
                onResize: canResize
                    ? () => _closeThen(
                        () => _commit.showResizePaneChooser(sessions, window),
                      )
                    : null,
                onClose: canClose
                    ? () => _closeThen(
                        () => _commit.confirmAndKillPane(
                          paneId: pane.id,
                          paneTitle: herdrPaneLabel(pane, l10n),
                          isLastPane: window.panes.length == 1,
                          isLastTab: workspace.windows.length == 1,
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }

  /// 先关闭面板再启动 mutation 操作（保持与 HEAD `_closeSelectorThen`
  /// 相同的「pop → 等待 200ms → 启动」顺序。让面板的 dismiss 动画
  /// 在对话框出现前就开始播放）。
  void _closeThen(VoidCallback action) {
    Navigator.pop(_host.context);
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (_host.isMounted && !_host.isDisposed) action();
    });
  }

  /// 当前显示中的 workspace / tab / pane 的 id（供 H-1 高亮判定）。
  String? get contextSessionId => _host.display?.workspaceId;
  String? get contextSessionLabel => _host.display?.workspaceLabel;
  String? get contextTabId => _host.display?.tabId;

  /// H-1：session 高亮（与 HEAD 的 `_isCurrentSession` 相同）。
  ///
  /// 首要判据是与当前 session ID 一致。仅在 sessionId 未知时
  /// 回退到按名称匹配（旧行为）。同时也判定 pane ID 的归属。
  bool _isCurrentSession(MultiplexerSession session) {
    final currentSessionId = contextSessionId;
    final sessionId = session.id;
    if (currentSessionId != null && currentSessionId.isNotEmpty) {
      if (sessionId != null && sessionId == currentSessionId) return true;
      final paneId = _host.paneId;
      if (paneId != null &&
          sessionId != null &&
          paneId.startsWith('$sessionId:')) {
        return true;
      }
      return false;
    }
    if (session.name == contextSessionLabel) return true;
    final paneId = _host.paneId;
    return sessionId != null &&
        paneId != null &&
        paneId.startsWith('$sessionId:');
  }

  /// H-1：window 高亮（与 HEAD 的 `_isCurrentWindow` 相同）。
  ///
  /// 已知 [contextTabId] 时只按 ID 一致判定。
  bool _isCurrentWindow(MultiplexerWindow window) {
    final currentWindowId = contextTabId;
    if (currentWindowId != null && currentWindowId.isNotEmpty) {
      return window.id == currentWindowId;
    }
    return window.id == currentWindowId;
  }
}
