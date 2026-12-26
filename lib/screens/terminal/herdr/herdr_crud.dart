import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../theme/design_colors.dart';
import 'herdr_types.dart';

/// herdr 的 pane/tab CRUD（close / rename / zoom / create tab）和确认弹窗。
class HerdrCrudFlow {
  HerdrCrudFlow(this._host);

  final HerdrHost _host;

  /// 关闭 pane 的确认弹窗（T17、Q-03/R2）。按是否连锁 close 区分提示。
  void confirmAndKillPane({
    required String paneId,
    required String paneTitle,
    required bool isLastPane,
    required bool isLastTab,
  }) {
    final isDark = Theme.of(_host.context).brightness == Brightness.dark;
    showDialog(
      context: _host.context,
      builder: (dialogContext) {
        final String message;
        if (isLastPane && isLastTab) {
          message = _host.context.l10n.termClosePaneHerdrLastBoth;
        } else if (isLastPane) {
          message = _host.context.l10n.termClosePaneHerdrLast;
        } else {
          message = _host.context.l10n.termClosePaneConfirm(paneTitle);
        }
        return AlertDialog(
          backgroundColor: isDark
              ? DesignColors.surfaceDark
              : DesignColors.surfaceLight,
          title: Text(
            _host.context.l10n.termClosePaneTitle,
            style: TextStyle(
              color: isDark
                  ? DesignColors.textPrimary
                  : DesignColors.textPrimaryLight,
            ),
          ),
          content: Text(
            message,
            style: TextStyle(
              color: isDark
                  ? DesignColors.textSecondary
                  : DesignColors.textSecondaryLight,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                _host.context.l10n.termCancel,
                style: TextStyle(
                  color: isDark
                      ? DesignColors.textSecondary
                      : DesignColors.textSecondaryLight,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                killPane(paneId: paneId);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: DesignColors.error,
                foregroundColor: Colors.white,
              ),
              child: Text(_host.context.l10n.termClose),
            ),
          ],
        );
      },
    );
  }

  /// 关闭 herdr 的 pane（`PaneWriter.closePane`）。成功后走单一路径同步。
  Future<void> killPane({required String paneId}) async {
    if (!_host.can(const PaneCapabilities(close: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;

    _host.cancelPollTimer();
    try {
      await writer.closePane(paneId);
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'close pane sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'close');
    } finally {
      if (_host.isMounted && !_host.isDisposed) _host.startPolling();
    }
  }

  /// 修改 pane 标签（`PaneWriter.renamePane`）。
  Future<void> renamePane(String paneId, String label) async {
    if (!_host.can(const PaneCapabilities(rename: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;
    try {
      await writer.renamePane(paneId, label);
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'rename pane sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'rename pane');
    }
  }

  /// pane zoom 开关（`PaneWriter.zoomPane`）。
  Future<void> zoomPane(String paneId) async {
    if (!_host.can(const PaneCapabilities(zoom: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;
    try {
      await writer.zoomPane(paneId, mode: 'toggle');
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'zoom pane sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'zoom');
    }
  }

  /// 修改 tab 标签的弹窗（Q-05）。输入后执行 [renameTab]。
  void showRenameTabDialog(
    MultiplexerSession workspace,
    MultiplexerWindow tab,
  ) {
    final tabId = tab.id;
    if (tabId == null) return;
    _host
        .showLabelInputDialog(
          HerdrLabelDialogArgs(
            title: _host.context.l10n.termRenameTabTitle,
            labelText: _host.context.l10n.termTabLabel,
            hintText: _host.context.l10n.termRenameTabHint,
            initialValue: tab.name,
            confirmLabel: _host.context.l10n.termRename,
          ),
        )
        .then((label) {
          if (label == null || !_host.isMounted) return;
          final trimmed = label.trim();
          if (trimmed.isEmpty || trimmed == tab.name) return;
          renameTab(tabId, trimmed);
        });
  }

  /// New Tab 标签输入弹窗（任务②）。空输入等同于默认名。
  void showCreateTabDialog(MultiplexerSession workspace) {
    final workspaceId = workspace.id;
    if (workspaceId == null) return;
    _host
        .showLabelInputDialog(
          HerdrLabelDialogArgs(
            title: _host.context.l10n.termNewTab,
            labelText: _host.context.l10n.termTabLabel,
            hintText: _host.context.l10n.termNewTabHint,
            confirmLabel: _host.context.l10n.termCreate,
            allowEmpty: true,
          ),
        )
        .then((label) {
          if (label == null || !_host.isMounted || _host.isDisposed) return;
          final normalized = label.trim().isEmpty ? null : label;
          createTab(workspaceId, label: normalized, focus: true);
        });
  }

  /// 修改 tab 标签（`PaneWriter.renameTab`）。
  Future<void> renameTab(String tabId, String label) async {
    if (!_host.can(const PaneCapabilities(rename: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;
    try {
      await writer.renameTab(tabId, label);
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'rename tab sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'rename tab');
    }
  }

  /// 创建 tab（`PaneWriter.createTab`）。带 [focus] 的用 followBackendFocus 同步。
  Future<void> createTab(
    String workspaceId, {
    String? label,
    bool? focus,
  }) async {
    if (!_host.can(const PaneCapabilities(tabCrud: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;
    try {
      await writer.createTab(workspaceId, label: label, focus: focus);
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(
        eventLabel: 'create tab sync',
        policy: focus == true
            ? HerdrSyncTargetPolicy.followBackendFocus
            : HerdrSyncTargetPolicy.preserveCurrent,
      );
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'create tab');
    }
  }

  /// 关闭 tab 的确认弹窗（Q-05、连锁 close 确认）。
  void confirmAndCloseTab({
    required MultiplexerSession workspace,
    required MultiplexerWindow tab,
    required bool isLastTab,
  }) {
    final tabId = tab.id;
    if (tabId == null) return;
    final isDark = Theme.of(_host.context).brightness == Brightness.dark;
    final message = isLastTab
        ? _host.context.l10n.termCloseTabLast
        : _host.context.l10n.termCloseTabConfirm(tab.name);
    showDialog(
      context: _host.context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: isDark
            ? DesignColors.surfaceDark
            : DesignColors.surfaceLight,
        title: Text(
          _host.context.l10n.termCloseTabTitle,
          style: TextStyle(
            color: isDark
                ? DesignColors.textPrimary
                : DesignColors.textPrimaryLight,
          ),
        ),
        content: Text(
          message,
          style: TextStyle(
            color: isDark
                ? DesignColors.textSecondary
                : DesignColors.textSecondaryLight,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(
              _host.context.l10n.termCancel,
              style: TextStyle(
                color: isDark
                    ? DesignColors.textSecondary
                    : DesignColors.textSecondaryLight,
              ),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              closeTab(tabId: tabId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: DesignColors.error,
              foregroundColor: Colors.white,
            ),
            child: Text(_host.context.l10n.termClose),
          ),
        ],
      ),
    );
  }

  /// 关闭 tab（`PaneWriter.closeTab`）。
  Future<void> closeTab({required String tabId}) async {
    if (!_host.can(const PaneCapabilities(tabCrud: true))) return;
    final writer = _host.paneWriter;
    if (writer == null) return;
    try {
      await writer.closeTab(tabId);
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'close tab sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'close tab');
    }
  }
}
