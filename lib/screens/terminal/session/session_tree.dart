// 会话树刷新（session-tree，迁自原 L1958-2009）。
import 'dart:async';

import '../../../../providers/active_session_provider.dart';
import '../../../../providers/ssh_provider.dart';
import '../../../../services/tmux/ssh_tmux_command_executor.dart';
import '../../../../providers/tmux_provider.dart';
import 'session_env.dart';
import 'session_runtime.dart';

/// 每 10 秒刷新一次会话树（注入给 `SessionRuntimeController`）。
class SessionTreeRefresher {
  SessionTreeRefresher(this.env, this.runtime);

  final SessionEnv env;
  final SessionRuntimeController runtime;

  /// 迁自 `_refreshSessionTree`。
  Future<void> refreshSessionTree() async {
    if (!runtime.canPoll || env.host.isDisposed) {
      return;
    }
    final sshClient = env.ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      return;
    }

    try {
      final sessions = await env.tmux.listAllPanes(sshClient.tmuxExecutor);
      if (!env.host.isMounted || env.host.isDisposed) return;
      env.ref.read(tmuxProvider.notifier).updateSessions(sessions);
      final refreshedSession = env.ref.read(tmuxProvider).activeSession;
      if (refreshedSession != null) {
        env.ref
            .read(activeSessionsProvider.notifier)
            .updateWindowCount(
              env.host.connectionId,
              refreshedSession.name,
              refreshedSession.windows.length,
              sessionId: refreshedSession.id,
            );
      }
    } catch (_) {
      // 会话树刷新错误静默忽略（下次轮询重试）
    }
  }

  /// 启动每 10 秒的会话树刷新（`_startTreeRefresh`）。
  void startTreeRefresh() {
    runtime.treeRefreshTimer?.cancel();
    if (!runtime.canPoll) return;
    runtime.treeRefreshTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!runtime.isPolling) {
        refreshSessionTree();
      }
    });
  }
}
