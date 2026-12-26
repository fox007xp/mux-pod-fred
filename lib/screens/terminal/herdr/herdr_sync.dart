import '../../../l10n/l10n_ext.dart';
import '../../../services/backend/domain/multiplexer_pane.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../services/herdr/herdr_errors.dart';
import '../../../services/herdr/herdr_models.dart';
import '../../../services/herdr/herdr_to_domain.dart';
import '../../../providers/ssh_provider.dart';
import 'herdr_messages.dart';
import 'herdr_types.dart';

/// herdr 的异步流程（轮询异常、目标重解析、重连、变更后同步）。
///
/// **H5/T18 单一路径**：变更成功后的同步全部收口到 [syncAfterMutation]，
/// 防止漏调或状态不一致。数据拉取统一收口到 [fetchHerdrSessions]
/// （T5：拉取与错误分类由共享辅助方法负责）。
class HerdrSyncFlow {
  HerdrSyncFlow(this._host);

  final HerdrHost _host;

  /// herdr 快照获取的共享辅助方法（T5 / M-3）。
  /// server-down 交给 [handleServerDown] 处理，终态（isTerminal）交给
  /// [_notifyHerdrTargetLost]，选择器相关错误统一用 SnackBar 提示。
  Future<List<MultiplexerSession>?> fetchHerdrSessions({
    bool force = false,
    required String eventLabel,
    required bool isTerminal,
  }) async {
    final cache = _host.snapshotCache;
    if (cache == null) {
      _host.recordSwitchEvent('$eventLabel: no snapshot cache');
      if (isTerminal) notifyHerdrTargetLost();
      return null;
    }

    final HerdrSnapshot snapshot;
    try {
      snapshot = await cache.get(force: force);
    } catch (e) {
      if (!_host.isMounted || _host.isDisposed) return null;
      if (isServerDownException(e)) {
        _host.recordSwitchEvent('server-down detected (${e.runtimeType})');
        await handleServerDown(e);
      } else if (isTerminal) {
        _host.recordSwitchEvent('$eventLabel: snapshot fetch error');
        notifyHerdrTargetLost();
      } else {
        _host.recordSwitchEvent(
          '$eventLabel: snapshot fetch error (${e.runtimeType})',
        );
        herdrShowError(
          // ignore: use_build_context_synchronously
          _host.context,
          _host.context.l10n.termFailedToLoadHerdrTree(e.toString()),
          retry: _host.resumePolling,
        );
      }
      return null;
    }
    return snapshot.toDomainSessions();
  }

  /// 轮询异常按类型分流处理（A2 / R1）。
  Future<void> handlePollError(Object e) async {
    if (isHerdrTargetNotFound(e)) {
      _host.recordSwitchEvent('target-not-found detected (${e.runtimeType})');
      await handleTargetNotFound();
    } else if (isServerDownException(e)) {
      _host.recordSwitchEvent('server-down detected (${e.runtimeType})');
      await handleServerDown(e);
    } else {
      _host.recordSwitchEvent('poll error (${e.runtimeType})');
      if (!_host.isDisposed) {
        final currentState = _host.ref.read(sshProvider);
        if (!currentState.isReconnecting) {
          _host.attemptReconnect();
        }
      }
    }
  }

  /// target-not-found 后的目标重解析与升级处理（A2）。
  Future<void> handleTargetNotFound() async {
    final sessions = await fetchHerdrSessions(
      force: true,
      eventLabel: 're-resolve failed',
      isTerminal: true,
    );
    if (sessions == null || !_host.isMounted || _host.isDisposed) return;

    final currentPaneId = _host.paneId;
    final resolved = resolveTargetFromSessions(
      sessions,
      preferredPaneId: currentPaneId,
    );
    if (resolved == null) {
      _host.recordSwitchEvent('re-resolve failed: target missing');
      _host.setIndicatorData(null);
      notifyHerdrTargetLost();
      return;
    }

    _host.recordSwitchEvent('re-resolve succeeded -> ${resolved.paneId}');
    if (resolved.paneId != currentPaneId) {
      _host.switchTarget(
        resolved.paneId,
        workspaceId: resolved.workspaceId,
        tabId: resolved.tabId,
        tabLabel: resolved.tabLabel,
      );
    }
    _host.setIndicatorData(sessions);
  }

  /// 重连后的目标重新解析（T9a），可继续时返回 true。
  Future<bool> reResolveAfterReconnect() async {
    final sessions = await fetchHerdrSessions(
      force: true,
      eventLabel: 're-resolve failed after reconnect',
      isTerminal: true,
    );
    if (sessions == null || !_host.isMounted || _host.isDisposed) return false;

    final currentPaneId = _host.paneId;
    final resolved = resolveTargetFromSessions(
      sessions,
      preferredPaneId: currentPaneId,
    );
    if (resolved == null) {
      _host.recordSwitchEvent(
        're-resolve failed after reconnect: target missing',
      );
      _host.setIndicatorData(null);
      notifyHerdrTargetLost();
      return false;
    }

    _host.recordSwitchEvent('re-resolve after reconnect -> ${resolved.paneId}');
    if (resolved.paneId != currentPaneId) {
      _host.switchTarget(
        resolved.paneId,
        workspaceId: resolved.workspaceId,
        tabId: resolved.tabId,
        tabLabel: resolved.tabLabel,
      );
    }
    _host.setIndicatorData(sessions);
    return true;
  }

  /// **H5/T18 单一路径**：变更成功后的会话树同步。
  Future<bool> syncAfterMutation({
    String eventLabel = 'mutation sync',
    HerdrSyncTargetPolicy policy = HerdrSyncTargetPolicy.preserveCurrent,
  }) async {
    final sessions = await fetchHerdrSessions(
      force: true,
      eventLabel: eventLabel,
      isTerminal: true,
    );
    if (sessions == null || !_host.isMounted || _host.isDisposed) return false;

    final currentPaneId = _host.paneId;
    var resolved = switch (policy) {
      HerdrSyncTargetPolicy.preserveCurrent => resolveTargetFromSessions(
        sessions,
        preferredPaneId: currentPaneId,
      ),
      HerdrSyncTargetPolicy.followBackendFocus =>
        resolveFocusedPaneFromSessions(sessions),
    };
    resolved ??= resolveTargetFromSessions(
      sessions,
      preferredPaneId: currentPaneId,
    );
    if (resolved == null) {
      _host.recordSwitchEvent('$eventLabel: no target remains');
      notifyHerdrTargetLost();
      return false;
    }

    if (resolved.paneId != currentPaneId) {
      _host.recordSwitchEvent('$eventLabel -> ${resolved.paneId}');
      _host.switchTarget(
        resolved.paneId,
        workspaceId: resolved.workspaceId,
        tabId: resolved.tabId,
        tabLabel: resolved.tabLabel,
      );
    }

    _host.setIndicatorData(sessions);
    _host.boostPolling();
    return true;
  }

  /// 从通用 domain 会话树中重新解析要展示的窗格（T5）。
  HerdrResolvedTarget? resolveTargetFromSessions(
    List<MultiplexerSession> sessions, {
    String? preferredPaneId,
  }) {
    for (final id in [preferredPaneId, _host.initialPaneId, _host.lastPaneId]) {
      if (id == null) continue;
      final pane = findPane(sessions, id);
      if (pane != null) return resolvedTargetOf(sessions, pane);
    }

    MultiplexerSession? workspace;
    final requestedId = _host.sessionId;
    if (requestedId != null && requestedId.isNotEmpty) {
      for (final session in sessions) {
        if (session.id == requestedId) {
          workspace = session;
          break;
        }
      }
    }
    if (workspace == null) {
      final label = _host.workspaceLabel;
      if (label != null && label.isNotEmpty) {
        for (final session in sessions) {
          if (session.name == label || session.id == label) {
            workspace = session;
            break;
          }
        }
      }
    }
    workspace ??= sessions.firstOrNull;
    if (workspace == null) return null;

    final focusedTab = workspace.windows.where((w) => w.active).firstOrNull;
    final tab = focusedTab ?? workspace.windows.firstOrNull;
    if (tab != null) {
      final focusedPane = tab.panes.where((p) => p.active).firstOrNull;
      if (focusedPane != null) {
        return resolvedTargetOf(sessions, focusedPane);
      }
      if (tab.panes.isNotEmpty) {
        return resolvedTargetOf(sessions, tab.panes.first);
      }
    }

    final workspacePanes = [for (final w in workspace.windows) ...w.panes];
    final workspaceFocused = workspacePanes.where((p) => p.active).firstOrNull;
    if (workspaceFocused != null) {
      return resolvedTargetOf(sessions, workspaceFocused);
    }
    if (workspacePanes.isNotEmpty) {
      return resolvedTargetOf(sessions, workspacePanes.first);
    }

    final allPanes = [
      for (final s in sessions)
        for (final w in s.windows) ...w.panes,
    ];
    final globalFocused = allPanes.where((p) => p.active).firstOrNull;
    if (globalFocused != null) {
      return resolvedTargetOf(sessions, globalFocused);
    }
    if (allPanes.isNotEmpty) {
      return resolvedTargetOf(sessions, allPanes.first);
    }
    return null;
  }

  /// 从 [sessions] 中查找与 [paneId] 匹配的 [MultiplexerPane]。
  MultiplexerPane? findPane(List<MultiplexerSession> sessions, String paneId) {
    for (final session in sessions) {
      for (final window in session.windows) {
        for (final pane in window.panes) {
          if (pane.id == paneId) return pane;
        }
      }
    }
    return null;
  }

  /// 返回 [pane] 所属 workspace / tab 的实际值，封装为 [HerdrResolvedTarget]。
  HerdrResolvedTarget resolvedTargetOf(
    List<MultiplexerSession> sessions,
    MultiplexerPane pane,
  ) {
    for (final session in sessions) {
      for (final window in session.windows) {
        if (window.panes.any((p) => p.id == pane.id)) {
          return HerdrResolvedTarget(
            paneId: pane.id,
            workspaceId: session.id ?? pane.id.split(':').first,
            tabId: window.id ?? herdrTabIdFromPaneId(pane.id),
            tabLabel: window.name,
          );
        }
      }
    }
    return HerdrResolvedTarget(
      paneId: pane.id,
      workspaceId: pane.id.split(':').first,
      tabId: herdrTabIdFromPaneId(pane.id),
    );
  }

  /// 供 [followBackendFocus] 使用的目标解析（缺少 focused 信息时返回 null）。
  HerdrResolvedTarget? resolveFocusedPaneFromSessions(
    List<MultiplexerSession> sessions,
  ) {
    final workspace = findWorkspace(sessions, _host.display);
    if (workspace == null) return null;
    final focusedTab = workspace.windows.where((w) => w.active).firstOrNull;
    final focusedPane = focusedTab?.panes.where((p) => p.active).firstOrNull;
    if (focusedPane == null) return null;
    return resolveWorkspaceTarget(sessions, workspace);
  }

  /// 解析 [workspace] 中要展示的窗格。
  HerdrResolvedTarget? resolveWorkspaceTarget(
    List<MultiplexerSession> sessions,
    MultiplexerSession workspace,
  ) {
    final focusedTab = workspace.windows.where((w) => w.active).firstOrNull;
    final tab = focusedTab ?? workspace.windows.firstOrNull;
    if (tab != null) {
      final focusedPane = tab.panes.where((p) => p.active).firstOrNull;
      if (focusedPane != null) {
        return resolvedTargetOf(sessions, focusedPane);
      }
      if (tab.panes.isNotEmpty) {
        return resolvedTargetOf(sessions, tab.panes.first);
      }
    }
    final workspacePanes = [for (final w in workspace.windows) ...w.panes];
    final workspaceFocused = workspacePanes.where((p) => p.active).firstOrNull;
    if (workspaceFocused != null) {
      return resolvedTargetOf(sessions, workspaceFocused);
    }
    if (workspacePanes.isNotEmpty) {
      return resolvedTargetOf(sessions, workspacePanes.first);
    }
    return null;
  }

  /// 查找当前展示的 workspace（供选择器与 followBackendFocus 使用，T4）。
  MultiplexerSession? findWorkspace(
    List<MultiplexerSession> sessions,
    HerdrDisplayData? display,
  ) {
    final id = display?.workspaceId;
    final label = display?.workspaceLabel;
    for (final session in sessions) {
      if (id != null && session.id == id) return session;
      if (label != null && session.name == label) return session;
    }
    return null;
  }

  /// 查找当前展示的 tab（T4）。
  MultiplexerWindow? findWindow(
    MultiplexerSession? session,
    HerdrDisplayData? display,
  ) {
    final tabId = display?.tabId;
    if (session == null || tabId == null) return null;
    for (final window in session.windows) {
      if (window.id == tabId) return window;
    }
    return null;
  }

  /// server-down 的升级处理（A2 / R1）。
  Future<void> handleServerDown(Object e) async {
    _host.setIndicatorData(null);
    _host.suspendPolling();
    _host.snapshotCache?.invalidate();
    if (_host.isMounted && !_host.isDisposed) {
      herdrShowError(
        _host.context,
        _host.context.l10n.termHerdrServerNotResponding(e.toString()),
        retry: _host.resumePolling,
      );
    }
  }

  /// 通知终态错误（重解析后目标仍不存在），不触发重连（A2 / R1）。
  void notifyHerdrTargetLost() {
    if (!_host.isMounted || _host.isDisposed) return;
    _host.setIndicatorData(null);
    _host.suspendPolling();
    herdrShowError(
      _host.context,
      _host.context.l10n.termHerdrTargetPaneNotFound,
      retry: _host.resumePolling,
    );
  }

  /// 对 herdr 变更失败进行分类、提示并执行后续处理（T19 / S4）。
  Future<void> handleMutationError(
    Object e, {
    required String operationLabel,
  }) async {
    if (!_host.isMounted || _host.isDisposed) return;
    switch (const HerdrMutationErrorClassifier().classify(e)) {
      case HerdrMutationClass.targetNotFound:
        _host.recordSwitchEvent(
          'mutation $operationLabel: target-not-found (${e.runtimeType})',
        );
        herdrShowTargetNotFound(_host.context);
        await syncAfterMutation(eventLabel: '$operationLabel re-sync');
      case HerdrMutationClass.invalidKey:
        _host.recordSwitchEvent(
          'mutation $operationLabel: invalid_key (${e.runtimeType})',
        );
        herdrShowInvalidKey(_host.context);
      case HerdrMutationClass.noop:
        final noop = e as PaneOperationNoopException;
        _host.recordSwitchEvent(
          'mutation $operationLabel: no-op '
          '(reason: ${noop.reason ?? '<null>'})',
        );
        herdrShowNoop(_host.context, noop);
      case HerdrMutationClass.serverDown:
        _host.recordSwitchEvent(
          'mutation $operationLabel: server-down (${e.runtimeType})',
        );
        await handleServerDown(e);
      case HerdrMutationClass.sshDisconnected:
      case HerdrMutationClass.other:
        _host.recordSwitchEvent(
          'mutation $operationLabel: error (${e.runtimeType})',
        );
        // #125：包括断连在内统一走错误提示（重连统一交由 Path B 的
        // 轮询检测负责，此处不再尝试重连）。
        herdrShowMutation(
          _host.context,
          _host.context.l10n.termOperationFailed(operationLabel, e.toString()),
        );
    }
  }
}
