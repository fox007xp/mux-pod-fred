// 连接~断开~重连流程（session-connection，迁出源 L1200-1520 / L3107-3125 /
// L3126 / L3150 / L6867-7275）。
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../providers/active_session_provider.dart';
import '../../../../providers/connection_provider.dart';
import '../../../../providers/settings_provider.dart';
import '../../../../providers/ssh_provider.dart';
import '../../../../providers/terminal_display_provider.dart';
import '../../../../services/backend/backend_type.dart';
import '../../../../services/backend/domain/multiplexer_backend.dart';
import '../../../../services/keychain/secure_storage.dart';
import '../../../../services/ssh/ssh_client.dart';
import '../../../../services/ssh/ssh_proxy_connection_error.dart'
    show SshProxyConnectionError;
import '../../../../services/ssh/ssh_proxy_options_resolver.dart'
    show SshProxyOptionsResolver;
import '../../../../services/tmux/ssh_tmux_command_executor.dart';
import '../../../../services/tmux/tmux_models.dart';
import '../../../../providers/tmux_provider.dart';
import '../../../../theme/design_colors.dart';
import '../../../l10n/l10n_ext.dart';
import '../../connections/connection_form_screen.dart';
import '../target_source.dart';
import 'session_confirm_dialogs.dart';
import 'session_env.dart';
import 'session_runtime.dart';

/// 连接、断开、重连的执行（SessionRuntimeController 的协作部分）。
class SessionConnectionFlow {
  SessionConnectionFlow(
    this.env,
    this.runtime, {
    required SessionConfirmDialogs dialogs,
  }) : _dialogs = dialogs;

  final SessionEnv env;
  final SessionRuntimeController runtime;
  final SessionConfirmDialogs _dialogs;

  final SecureStorageService _secureStorage = SecureStorageService();

  // ---------------------------------------------------------------------------
  // 首次连接（`_connectAndSetup`，迁出源 L1254-1520）
  // ---------------------------------------------------------------------------

  Future<void> connectAndSetup() async {
    if (!env.host.isMounted) {
      return;
    }
    env.host.markNeedsBuild();
    runtime.isConnecting = true;
    runtime.connectionError = null;

    try {
      // 1. 获取连接信息
      final connection = env.ref
          .read(connectionsProvider.notifier)
          .getById(env.host.connectionId);
      if (connection == null) {
        throw Exception('Connection not found');
      }

      // 1.5. 确定 backend 类型
      final isHerdr = connection.multiplexer.backend == BackendType.herdr;
      runtime.backendKind = isHerdr
          ? MultiplexerBackendKind.herdr
          : MultiplexerBackendKind.tmux;

      // 2. 获取认证信息
      final options = await _getAuthOptions(connection);
      if (!env.host.isMounted || env.host.isDisposed) {
        return;
      }

      // 3. SSH 连接（不启动 shell，只用 exec）
      final sshNotifier = env.ref.read(sshProvider.notifier);
      await sshNotifier.connectWithoutShell(connection, options);
      if (!env.host.isMounted || env.host.isDisposed) {
        return;
      }

      final client = sshNotifier.client;
      if (client == null) {
        throw Exception(
          env.ref.read(sshProvider).error ?? 'SSH client is not available',
        );
      }

      // 模式重置
      env.input.resetTerminalMode();

      // 3.4. herdr：设置会话后结束
      if (isHerdr) {
        await unselectedHerdrSetup(client);
        if (!env.host.isMounted || env.host.isDisposed) return;
        env.host.markNeedsBuild();
        runtime.isConnecting = false;
        return;
      }

      // 3.5. 获取 tmux 版本
      try {
        runtime.tmuxVersion = await env.tmux.getVersion(client.tmuxExecutor);
      } catch (_) {
        runtime.tmuxVersion = null;
      }

      // 配置 tmux 的 pane 内容读取
      runtime.recreatePaneReader?.call();
      if (runtime.paneReader == null) {
        throw Exception('Pane content reader is not available');
      }

      // 4. 获取整棵会话树
      await runtime.refreshSessionTree?.call();
      if (!env.host.isMounted || env.host.isDisposed) {
        return;
      }

      final tmuxState = env.ref.read(tmuxProvider);
      final sessions = tmuxState.sessions;

      // 5. 选择或新建会话
      String sessionName;
      if (env.host.sessionName != null) {
        final existingIndex = sessions.indexWhere(
          (s) => s.name == env.host.sessionName,
        );
        if (existingIndex >= 0) {
          sessionName = sessions[existingIndex].name;
        } else {
          final requestedName = env.host.sessionName!;
          // 审计项 10：指定的会话在服务器上已不存在时先确认，选"新建"才创建。
          // 等用户选择期间不算"连接中"，先收起加载动画。
          runtime.isConnecting = false;
          env.host.markNeedsBuild();
          final create = await _dialogs.confirmCreateMissingSession(
            sessionName: requestedName,
          );
          if (!env.host.isMounted || env.host.isDisposed) return;
          if (!create) {
            // 取消：不新建会话，断开并退出终端页。
            // ignore: use_build_context_synchronously
            await disconnect(env.host.context);
            return;
          }
          runtime.isConnecting = true;
          env.host.markNeedsBuild();
          final sshClient = env.ref.read(sshProvider.notifier).client;
          if (sshClient != null) {
            await env.tmux.createSession(
              sshClient.tmuxExecutor,
              name: requestedName,
              detached: true,
            );
          }
          if (!env.host.isMounted || env.host.isDisposed) return;
          await runtime.refreshSessionTree?.call();
          if (!env.host.isMounted || env.host.isDisposed) return;
          sessionName = requestedName;
        }
      } else if (sessions.isNotEmpty) {
        sessionName = sessions.first.name;
      } else {
        final sshClient = env.ref.read(sshProvider.notifier).client;
        sessionName = 'muxpod-${DateTime.now().millisecondsSinceEpoch}';
        if (sshClient != null) {
          await env.tmux.createSession(
            sshClient.tmuxExecutor,
            name: sessionName,
            detached: true,
          );
        }
        if (!env.host.isMounted || env.host.isDisposed) return;
        await runtime.refreshSessionTree?.call();
        if (!env.host.isMounted || env.host.isDisposed) return;
      }

      // 5.5. 首页"最近会话"同步：进终端时把该服务器的会话列表写回，首页不用手动刷新。
      env.ref
          .read(activeSessionsProvider.notifier)
          .updateSessionsForConnection(
            connectionId: connection.id,
            connectionName: connection.name,
            host: connection.host,
            tmuxSessions: env.ref.read(tmuxProvider).sessions,
          );

      // 设置该会话的历史保留行数（best-effort）
      try {
        final historyLimit = env.ref
            .read(settingsProvider)
            .scrollbackLines
            .clamp(200, 20000)
            .toInt();
        final client = sshNotifier.client;
        if (client != null) {
          await env.tmux.setHistoryLimit(
            client.tmuxExecutor,
            historyLimit,
            target: sessionName,
          );
        }
      } catch (_) {}

      // 6. 设置活动 session/window/pane
      env.ref.read(tmuxProvider.notifier).setActiveSession(sessionName);

      // 6.1 恢复深链接或保存的 window/pane 位置
      _restoreWindowPanePosition(sshNotifier);

      // 7. 把 pane 信息通知给 TerminalDisplayProvider
      final activePane = env.ref.read(tmuxProvider).activePane;
      if (activePane != null) {
        debugPrint(
          '[Terminal] Pane size: ${activePane.width}x${activePane.height}',
        );
        env.ref.read(terminalDisplayProvider.notifier).updatePane(activePane);
        runtime.viewNotifier.value = runtime.viewNotifier.value.copyWith(
          paneWidth: activePane.width,
          paneHeight: activePane.height,
        );

        final client = sshNotifier.client;
        if (client != null) {
          await env.tmux.sendFocusIn(client.tmuxExecutor, activePane.id);
        }
      }

      // 7.5. 确定显示目标来源
      runtime.targetSource = TmuxTargetSource(
        () => env.ref.read(tmuxProvider.notifier).currentTarget,
      );

      // 8~9. 开始轮询与树更新
      runtime.startPolling();
      runtime.startTreeRefresh?.call();

      if (!env.host.isMounted) return;
      env.host.markNeedsBuild();
      runtime.isConnecting = false;

      // 10. 自动 resize
      if (env.ref.read(settingsProvider).isAutoResize) {
        runtime.scheduleInitialAutoResize?.call();
      }
    } on SshAuthenticationError catch (e) {
      if (!env.host.isMounted) return;
      final message = env.host.context.l10n.connPrivateKeyUnreadable;
      env.host.markNeedsBuild();
      runtime.isConnecting = false;
      runtime.connectionError = message;
      _showErrorSnackBar(
        e.toString(),
        title: env.host.context.l10n.termAuthenticationFailedTitle,
        onEditServer: openEditServerForm,
      );
    } on SshProxyConnectionError catch (e) {
      // resolver 的 fail-fast（缺少认证信息、密钥不可用）。
      // 直接显示带 hop 坐标的已本地化消息。
      if (!env.host.isMounted) return;
      env.host.markNeedsBuild();
      runtime.isConnecting = false;
      runtime.connectionError = e.message;
      // 审计项 3 之二：跳板机的凭据缺失或密钥不可用，要改服务器设置才能解决。
      _showErrorSnackBar(e.message, onEditServer: openEditServerForm);
    } catch (e) {
      if (!env.host.isMounted) return;
      env.host.markNeedsBuild();
      runtime.isConnecting = false;
      // 审计项 3：错误文本去掉异常类名前缀后再显示，取不到文本时回退到原文。
      final message = readableErrorText(e) ?? e.toString();
      runtime.connectionError = message;
      // 审计项 3 之二：认证失败（密码或密钥被拒）或跳板机连接失败时，给出
      // "编辑服务器"入口。
      final sshState = env.ref.read(sshProvider);
      _showErrorSnackBar(
        message,
        onEditServer: sshState.isAuthFailure || sshState.isProxyFailure
            ? openEditServerForm
            : null,
      );
    }
  }

  /// herdr：会话设置（迁出源 `_setupHerdrSession` → 委托给 herdr controller）。
  ///
  /// 按设计文档 §3「herdr 特有的都放进 herdr」，统一委托给 Env 的 herdr port
  /// （setupSession）。返回值由 herdr controller 处理。
  Future<void> unselectedHerdrSetup(SshClient client) async {
    await env.herdr.setupSession(client);
  }

  // ---------------------------------------------------------------------------
  // 重连成功（`_onReconnectSuccess`，迁出源 L1200-1242，C2 委托）
  // ---------------------------------------------------------------------------

  Future<void> onReconnectSuccess() async {
    if (!env.host.isMounted || env.host.isDisposed) return;

    env.input.resetTerminalMode();
    runtime.isPolling = false;
    runtime.recreatePaneReader?.call();

    if (runtime.backendKind == MultiplexerBackendKind.herdr) {
      final resolved = await env.herdr.reResolveAfterReconnect();
      if (resolved && !env.host.isDisposed) {
        runtime.pollingSuspended = false;
        runtime.startPolling();
      }
    } else {
      runtime.startPolling();
      runtime.startTreeRefresh?.call();
    }

    // C2：发送排队的输入（委托给 view-input）
    await env.input.flushInputQueue();

    if (env.host.isMounted) env.host.markNeedsBuild();
  }

  // ---------------------------------------------------------------------------
  // 自动重连（`_attemptReconnect`，迁出源 L3107-3125）
  // ---------------------------------------------------------------------------

  Future<void> attemptReconnect() async {
    if (env.host.isDisposed) return;

    final sshNotifier = env.ref.read(sshProvider.notifier);
    await sshNotifier.reconnect();

    if (!env.host.isMounted || env.host.isDisposed) return;
    // 失败时在下次轮询重试（重试上限在 sshProvider 侧）
  }

  // ---------------------------------------------------------------------------
  // 认证选项（`_getAuthOptions`，迁出源 L3126）
  // ---------------------------------------------------------------------------

  /// 解析认证信息、跳板机路径、keepalive 覆盖值（路径①）。
  ///
  /// 跳板机用 [SshProxyOptionsResolver] 解析（MR-8 契约：
  /// 解析失败抛 [SshProxyConnectionError]，由调用方 catch 后展示）。
  /// keepalive 由 UI 侧按「单连接 > 全局设置」解析后放进 options
  /// （🤝3，null = transport 侧的自动值）。
  Future<SshConnectOptions> _getAuthOptions(Connection connection) async {
    final proxyOptions = await const SshProxyOptionsResolver().resolve(
      connection.proxy,
      connectionId: connection.id,
      targetHost: connection.host,
      targetPort: connection.port,
      l10n: env.host.context.l10n,
    );
    final keepAliveTimeoutSeconds =
        connection.keepAliveTimeoutSeconds ??
        env.ref.read(settingsProvider).keepAliveTimeoutSeconds;

    if (connection.authMethod == 'key' && connection.keyId != null) {
      final privateKey = await _secureStorage.getPrivateKey(connection.keyId!);
      if (privateKey == null) {
        throw SshAuthenticationError(
          'Private key is not readable. Please re-import the key.',
        );
      }
      final passphrase = await _secureStorage.getPassphrase(connection.keyId!);
      return SshConnectOptions(
        privateKey: privateKey,
        passphrase: passphrase,
        multiplexer: connection.multiplexer,
        proxy: proxyOptions,
        keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
      );
    } else {
      final password = await _secureStorage.getPassword(connection.id);
      return SshConnectOptions(
        password: password,
        multiplexer: connection.multiplexer,
        proxy: proxyOptions,
        keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 断开（`_showDisconnectConfirmation` / `_disconnect`，迁出源 L6867-7275）
  // ---------------------------------------------------------------------------

  Future<void> _restoreWindowPanePosition(dynamic sshNotifier) async {
    // 恢复深链接或保存的 window/pane 位置
    if (env.host.deepLinkWindowName != null) {
      final tmuxState = env.ref.read(tmuxProvider);
      final session = tmuxState.activeSession;
      if (session != null) {
        final targetName = env.host.deepLinkWindowName!;
        TmuxWindow? window;
        for (final w in session.windows) {
          if (w.name == targetName || w.name.endsWith(':$targetName')) {
            window = w;
            break;
          }
        }
        if (window != null) {
          env.ref.read(tmuxProvider.notifier).setActiveWindow(window.index);
          if (env.host.deepLinkPaneIndex != null &&
              env.host.deepLinkPaneIndex! < window.panes.length) {
            final pane = window.panes[env.host.deepLinkPaneIndex!];
            env.ref.read(tmuxProvider.notifier).setActivePane(pane.id);
          }
        }
      }
    } else if (env.host.lastWindowIndex != null) {
      final tmuxState = env.ref.read(tmuxProvider);
      final session = tmuxState.activeSession;
      if (session != null) {
        final window = session.windows.firstWhere(
          (w) => w.index == env.host.lastWindowIndex,
          orElse: () => session.windows.first,
        );
        env.ref.read(tmuxProvider.notifier).setActiveWindow(window.index);
        if (env.host.lastPaneId != null) {
          final pane = window.panes.firstWhere(
            (p) => p.id == env.host.lastPaneId,
            orElse: () => window.panes.first,
          );
          env.ref.read(tmuxProvider.notifier).setActivePane(pane.id);
        }
      }
    }
  }

  /// 断开确认对话框（迁出源 L6867-6916）。
  void showDisconnectConfirmation(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: isDark
              ? DesignColors.surfaceDark
              : DesignColors.surfaceLight,
          title: Text(
            context.l10n.termDisconnectTitle,
            style: TextStyle(color: isDark ? Colors.white : Colors.black87),
          ),
          content: Text(
            context.l10n.termDisconnectConfirm,
            style: TextStyle(color: isDark ? Colors.white70 : Colors.black54),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                context.l10n.termCancel,
                style: TextStyle(
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(dialogContext);
                await disconnect(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: DesignColors.error,
                foregroundColor: Colors.white,
              ),
              child: Text(context.l10n.termClose),
            ),
          ],
        );
      },
    );
  }

  /// 断开 SSH 连接并返回上一页（迁出源 `_disconnect`）。
  Future<void> disconnect(BuildContext context) async {
    env.onDisconnect?.call();
    runtime.cancelPollTimers();

    // stale tmuxProvider 对策（T9）
    env.ref.read(tmuxProvider.notifier).clear();

    // 断开前把 resize 过的窗口恢复为自动大小（G2）
    final restore = runtime.restoreResizedWindows;
    if (restore != null) {
      await restore();
    }

    await env.ref.read(sshProvider.notifier).disconnect();

    if (env.host.isMounted) {
      // ignore: use_build_context_synchronously
      Navigator.pop(context);
    }
  }

  /// 从通信错误面板的"编辑服务器"打开当前连接的编辑表单。
  ///
  /// 保存后表单自己关闭，回到终端，再由用户点"立即重连"。
  void openEditServerForm() {
    Navigator.of(env.host.context).push(
      MaterialPageRoute(
        builder: (context) =>
            ConnectionFormScreen(connectionId: env.host.connectionId),
      ),
    );
  }

  /// 显示通信错误面板（#125，Retry = 重新 setup）。
  ///
  /// 从旧 SnackBar 换成了页面底部的红框面板。面板归 root 持有，
  /// 一直显示到点 × 或连接恢复。
  void _showErrorSnackBar(
    String message, {
    String? title,
    VoidCallback? onEditServer,
  }) {
    final label = title ?? env.host.context.l10n.termConnectionFailedTitle;
    env.host.showCommErrorPanel(
      title: label,
      body: label,
      detail: message,
      onRetry: connectAndSetup,
      onEditServer: onEditServer,
    );
  }
}
