import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/background/foreground_task_service.dart';
import '../services/network/network_monitor.dart';
import '../services/ssh/ssh_client.dart';
import 'connection_provider.dart';
import 'settings_provider.dart';
import 'ssh_connection_orchestrator.dart';
import 'ssh_reconnect_policy.dart';
import 'ssh_state.dart';

export 'ssh_state.dart';

/// 管理 SSH 连接的 Notifier
///
/// 公开门面（facade）：公开 [SshState]，组合连接编排器
/// （[SshConnectionOrchestrator]）与重连策略（[SshReconnectPolicy]）
/// ，在 build() 中统筹启动网络监听与注册 onDispose 清理，
/// 并将 SSH 所有公开 API 委托给 orchestrator / policy。
class SshNotifier extends Notifier<SshState> {
  final SshForegroundTaskService _foregroundService =
      SshForegroundTaskService();

  /// 连接编排（持有客户端、断线检测、执行重连）
  late final SshConnectionOrchestrator _orchestrator =
      SshConnectionOrchestrator(
        getState: () => state,
        updateState: (transform) {
          state = transform(state);
        },
        requestReconnect: () => _reconnectPolicy.reconnect(),
        shouldScheduleNextAttempt: () =>
            _reconnectPolicy.shouldScheduleNextAttempt,
        onLastConnected: (id) {
          ref.read(connectionsProvider.notifier).updateLastConnected(id);
        },
        startForeground: (connectionName, host, l10n) =>
            _foregroundService.startService(
              connectionName: connectionName,
              host: host,
              l10n: l10n,
            ),
        stopForeground: () => _foregroundService.stopService(),
        // 审计项 15：前台服务没启动时，按当前网络的后台模式决定是否提示通知权限。
        currentBackgroundMode: () => ref
            .read(settingsProvider)
            .backgroundModeFor(ref.read(networkMonitorProvider).kind),
        hasNotificationPermission: () =>
            _foregroundService.hasNotificationPermission(),
      );

  /// 重连策略（退避、网络监听）
  late final SshReconnectPolicy _reconnectPolicy = SshReconnectPolicy(
    reconnectAction: () => _orchestrator.reconnectConnection(),
    hasLastConnection: () => _orchestrator.hasCachedConnection,
    getState: () => state,
    updateState: (transform) {
      state = transform(state);
    },
  );

  @override
  SshState build() {
    // 监听网络状态
    final monitor = ref.read(networkMonitorProvider);
    _reconnectPolicy.startNetworkMonitoring(
      monitor.statusStream,
      anyChange: monitor.rawChanges.map<void>((_) {}),
    );

    // 注册资源清理回调
    ref.onDispose(() {
      _reconnectPolicy.stop();
      _orchestrator.dispose();
      _foregroundService.stopService();
    });
    return const SshState();
  }

  /// 断线检测回调（可由外部设置）
  void Function()? get onDisconnectDetected =>
      _orchestrator.onDisconnectDetected;
  set onDisconnectDetected(void Function()? v) =>
      _orchestrator.onDisconnectDetected = v;

  /// 重连成功回调（可由外部设置）
  void Function()? get onReconnectSuccess => _orchestrator.onReconnectSuccess;
  set onReconnectSuccess(void Function()? v) =>
      _orchestrator.onReconnectSuccess = v;

  /// 获取 SSH 客户端
  SshClient? get client => _orchestrator.client;

  /// 上次连接信息
  Connection? get lastConnection => _orchestrator.lastConnection;

  /// 上次连接选项
  SshConnectOptions? get lastOptions => _orchestrator.lastOptions;

  /// 建立 SSH 连接（带 shell，传统方式）
  Future<void> connect(Connection connection, SshConnectOptions options) =>
      _orchestrator.connect(connection, options);

  /// 建立 SSH 连接（不带 shell，供 tmux 命令方式使用）
  ///
  /// 只使用 exec()，因此不启动 shell。
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);

  /// 尝试重连
  ///
  /// 供自动重连使用，按指数退避无限重试。
  /// 网络离线时暂停，网络恢复时自动继续。
  Future<bool> reconnect() => _reconnectPolicy.reconnect();

  /// 立即尝试重连（供用户主动操作使用）
  Future<bool> reconnectNow() => _reconnectPolicy.reconnectNow();

  void setMaintenanceEnabled(bool enabled) {
    _orchestrator.setMaintenanceEnabled(enabled);
    _reconnectPolicy.setEnabled(enabled);
  }

  /// 前台服务没在运行时补启动一次（已连接且通知权限已授予才会启动）。
  Future<void> ensureForegroundService() =>
      _orchestrator.ensureForegroundService();

  Future<void> verifyOrReconnect() async {
    // A lifecycle resume must not tear down an initial/manual connection.
    if (state.isConnecting) return;
    if (state.isReconnecting) {
      // 重连等待中回到前台：不等退避，立即重试。
      _reconnectPolicy.onAppResumed();
      return;
    }
    // R48: 用户按提示去系统设置授予通知权限后回到前台，连接还在，但前台服务只在
    // 全新连接时启动。这里补启动一次；未授权或未连接时什么都不做。
    await ensureForegroundService();
    final current = client;
    if (current != null && await current.verifyConnection()) return;
    if (!ref.mounted ||
        current != client ||
        state.isConnecting ||
        state.isReconnecting) {
      return;
    }
    await _reconnectPolicy.reconnectNow();
  }

  /// 检查连接是否活跃
  bool checkConnection() => _orchestrator.checkConnection();

  /// 重置重连状态
  void resetReconnect() => _reconnectPolicy.reset();

  /// 断开连接
  Future<void> disconnect() async {
    // 取消重连定时器
    _reconnectPolicy.cancelTimer();
    await _orchestrator.disconnect();
  }

  /// 更新会话标题
  void updateSessionTitle(String title) {
    state = state.copyWith(sessionTitle: title);
  }

  /// 发送数据
  void write(String data) => _orchestrator.write(data);

  /// 修改终端尺寸
  void resize(int cols, int rows) => _orchestrator.resize(cols, rows);
}

/// SSH provider
final sshProvider = NotifierProvider<SshNotifier, SshState>(() {
  return SshNotifier();
});
