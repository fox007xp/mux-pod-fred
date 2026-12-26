import 'dart:async';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_lookup.dart';
import '../../services/background/power_policy.dart' show BackgroundMode;
import '../../services/ssh/ssh_client.dart';
import '../../services/ssh/ssh_proxy_connection_error.dart';
import 'connection_provider.dart';
import 'ssh_state.dart';

/// SSH 连接的编排（协作对象）
///
/// 只由 `ssh_provider.dart`（[SshNotifier]）创建和持有。
/// 负责 SSH 客户端的创建、销毁、持有，连接状态流订阅与断线检测，
/// 以及 write / resize / checkConnection。同时也是重连必需内部状态
/// （`_lastConnection` / `_lastOptions`）的持有者。
///
/// 与重连策略（[SshReconnectPolicy]）只通过闭包注入耦合，
/// 不持有类引用（无循环）。状态读写全部经由注入的
/// `getState` / `updateState`。
class SshConnectionOrchestrator {
  final SshState Function() _getState;
  final void Function(SshState Function(SshState)) _updateState;
  final Future<bool> Function() _requestReconnect;
  final bool Function() _shouldScheduleNextAttempt;
  final void Function(String connectionId) _onLastConnected;

  /// 前台服务的启动结果：true 表示服务已在运行（或本平台不需要）。
  final Future<bool> Function(
    String connectionName,
    String host,
    AppLocalizations l10n,
  )
  _startForeground;
  final Future<void> Function() _stopForeground;

  /// 当前后台模式（按当前网络类型解析）。"优先省电"时不提示通知权限。
  final BackgroundMode Function() _currentBackgroundMode;

  /// 通知权限是否已授予（只查询，不弹系统请求）。
  final Future<bool> Function() _hasNotificationPermission;

  /// 注入 SshClient 的创建（测试用，未注入时用真实实现）。
  final SshClient Function() _clientFactory;

  SshClient? _client;
  bool _maintenanceEnabled = true;
  void setMaintenanceEnabled(bool enabled) {
    _maintenanceEnabled = enabled;
    _client?.setMaintenanceEnabled(enabled);
  }

  // 重连用的缓存
  Connection? _lastConnection;
  SshConnectOptions? _lastOptions;

  // 连接状态监听用
  StreamSubscription<SshConnectionState>? _connectionStateSubscription;

  // 重连的 single-flight（Codex B3）：防止 timer callback 与 reconnectNow 同时
  // 执行，并共享进行中的结果。
  bool _reconnectInFlight = false;
  Completer<bool>? _reconnectInFlightResult;

  /// 断线检测回调（可从外部设置、回调的唯一持有者）
  void Function()? onDisconnectDetected;

  /// 重连成功回调（可从外部设置、回调的唯一持有者）
  void Function()? onReconnectSuccess;

  SshConnectionOrchestrator({
    required SshState Function() getState,
    required void Function(SshState Function(SshState)) updateState,
    required Future<bool> Function() requestReconnect,
    required bool Function() shouldScheduleNextAttempt,
    required void Function(String connectionId) onLastConnected,
    required Future<bool> Function(
      String connectionName,
      String host,
      AppLocalizations l10n,
    )
    startForeground,
    required Future<void> Function() stopForeground,
    required BackgroundMode Function() currentBackgroundMode,
    required Future<bool> Function() hasNotificationPermission,
    SshClient Function()? clientFactory,
  }) : _getState = getState,
       _updateState = updateState,
       _requestReconnect = requestReconnect,
       _shouldScheduleNextAttempt = shouldScheduleNextAttempt,
       _onLastConnected = onLastConnected,
       _startForeground = startForeground,
       _stopForeground = stopForeground,
       _currentBackgroundMode = currentBackgroundMode,
       _hasNotificationPermission = hasNotificationPermission,
       // 测试用注入（未注入时用真实实现。实现计划 §L4 测试10：重连时
       // 用 fake SshClient 收到的 options 行为来验证的注入点）。
       _clientFactory = clientFactory ?? SshClient.new;

  /// 按设置语言解析出的本地化字符串。
  AppLocalizations get _l10n => lookupL10n();

  /// 获取 SSH 客户端
  SshClient? get client => _client;

  /// 最近的连接信息
  Connection? get lastConnection => _lastConnection;

  /// 最近的连接选项
  SshConnectOptions? get lastOptions => _lastOptions;

  /// 是否已缓存可重连的连接信息
  bool get hasCachedConnection =>
      _lastConnection != null && _lastOptions != null;

  /// 建立 SSH 连接（带 shell、传统方式）
  Future<void> connect(Connection connection, SshConnectOptions options) async {
    _updateState(
      (s) => s.copyWith(
        connectionState: SshConnectionState.connecting,
        error: null,
        isNotificationPermissionDenied: false,
      ),
    );

    try {
      _client = _clientFactory()..setMaintenanceEnabled(_maintenanceEnabled);

      await _client!.connect(
        host: connection.host,
        port: connection.port,
        username: connection.username,
        options: options,
        l10n: _l10n,
      );

      await _client!.startShell();

      _updateState(
        (s) => s.copyWith(connectionState: SshConnectionState.connected),
      );

      // 更新最近连接时间
      _onLastConnected(connection.id);

      // 启动前台服务，在后台也保持连接
      final serviceStarted = await _startForeground(
        connection.name,
        connection.host,
        _l10n,
      );
      await _flagDeniedNotificationPermission(serviceStarted);
    } on SshConnectionError catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
          isProxyFailure: e is SshProxyConnectionError,
        ),
      );
      _client?.dispose();
      _client = null;
    } on SshAuthenticationError catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
          isAuthFailure: true,
        ),
      );
      _client?.dispose();
      _client = null;
    } catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
        ),
      );
      _client?.dispose();
      _client = null;
    }
  }

  /// 建立 SSH 连接（无 shell，用于 tmux 命令方式）
  ///
  /// 只使用 exec()，不启动 shell。
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) async {
    // 缓存供重连使用
    _lastConnection = connection;
    _lastOptions = options;

    // 取消已有的连接状态监听
    await _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;

    _updateState(
      (s) => s.copyWith(
        connectionState: SshConnectionState.connecting,
        error: null,
        isNotificationPermissionDenied: false,
        isReconnecting: false,
        reconnectAttempt: 0,
      ),
    );

    try {
      _client = _clientFactory()..setMaintenanceEnabled(_maintenanceEnabled);

      // 监听连接状态流（加快断线检测）
      _connectionStateSubscription = _client!.connectionStateStream.listen(
        _onConnectionStateChanged,
      );

      await _client!.connect(
        host: connection.host,
        port: connection.port,
        username: connection.username,
        options: options,
        l10n: _l10n,
      );

      // 不启动 shell（仅 exec）

      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.connected,
          isReconnecting: false,
          reconnectAttempt: 0,
        ),
      );

      // 更新最近连接时间
      _onLastConnected(connection.id);

      // 启动前台服务，在后台也保持连接
      final serviceStarted = await _startForeground(
        connection.name,
        connection.host,
        _l10n,
      );
      await _flagDeniedNotificationPermission(serviceStarted);
    } on SshConnectionError catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
          isProxyFailure: e is SshProxyConnectionError,
        ),
      );
      _client?.dispose();
      _client = null;
    } on SshAuthenticationError catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
          isAuthFailure: true,
        ),
      );
      _client?.dispose();
      _client = null;
    } catch (e) {
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: readableErrorText(e) ?? e.toString(),
        ),
      );
      _client?.dispose();
      _client = null;
    }
  }

  /// 前台服务没启动时，记下"通知权限被拒"（审计项 15）。
  ///
  /// startService 返回 false 不一定是权限问题，所以再确认权限确实未授予。
  /// 后台模式是"优先省电"时本来就不靠前台服务保持连接，不记。标志在
  /// [connect] / [connectWithoutShell] 开始时清掉，之后只在这里写一次；
  /// 自动重连（[reconnectConnection]）不经过这里。
  Future<void> _flagDeniedNotificationPermission(bool serviceStarted) async {
    if (serviceStarted) return;
    final bool granted;
    try {
      // 后台模式也在保护里：它读不到同样不能让已经连上的连接变成错误。
      if (_currentBackgroundMode() == BackgroundMode.powerSaving) return;
      granted = await _hasNotificationPermission();
    } catch (_) {
      // 查不到权限就不提示：这个提示不能让已经连上的连接变成错误。
      return;
    }
    if (granted) {
      return;
    }
    _updateState((s) => s.copyWith(isNotificationPermissionDenied: true));
  }

  /// 回到前台时补启动前台服务（R48）。
  ///
  /// 用户按"未授予通知权限"的提示去系统设置授权后回到应用：连接还在，但前台
  /// 服务只在全新连接时启动，自动重连也不启动它。这里在已连接、有缓存的连接
  /// 信息、且通知权限已授予时启动一次（服务已在运行时启动本身会直接返回）。
  /// 权限未授予时什么都不做，不会再弹系统权限框。
  Future<void> ensureForegroundService() async {
    try {
      if (!hasCachedConnection || !_getState().isConnected) return;
      if (!await _hasNotificationPermission()) return;
      final connection = _lastConnection!;
      await _startForeground(connection.name, connection.host, _l10n);
    } catch (_) {
      // 补启动失败就保持现状：它不能影响回到前台的其他逻辑，下次回到前台再试。
    }
  }

  /// 连接状态变化的处理函数
  ///
  /// 立即处理来自 keepalive 和 socket 的断线检测。
  void _onConnectionStateChanged(SshConnectionState newState) {
    // 从已连接状态变为断开/出错时
    if (_getState().isConnected &&
        (newState == SshConnectionState.error ||
            newState == SshConnectionState.disconnected)) {
      // 更新状态
      _updateState(
        (s) => s.copyWith(
          connectionState: newState,
          error: newState == SshConnectionState.error
              ? (_client?.lastError ?? _l10n.sshConnectionLost)
              : null,
        ),
      );

      // 调用断线检测回调
      onDisconnectDetected?.call();

      // 尝试自动重连（如果尚未在重连中）
      if (!_getState().isReconnecting) {
        _requestReconnect();
      }
    }
  }

  /// 实际的重连处理
  ///
  /// **single-flight（Codex B3）**：timer callback（[reconnect]）和
  /// [reconnectNow] 都可能同时调用，因此执行期间不重复执行，
  /// 并共享进行中的结果（也不会被旧的完成结果覆盖 state）。
  Future<bool> reconnectConnection() async {
    if (_reconnectInFlight) {
      return _reconnectInFlightResult?.future ?? false;
    }
    _reconnectInFlight = true;
    final completer = Completer<bool>();
    _reconnectInFlightResult = completer;
    try {
      if (_lastConnection == null || _lastOptions == null) {
        completer.complete(false);
        return false;
      }

      // 网络离线时中断。同时置起重连中与暂停两个标志，
      // 以便恢复 online 时（_onNetworkStatusChanged 只在 isPaused && isReconnecting
      // 时才恢复）能够自动恢复。
      if (!_getState().isNetworkAvailable) {
        _updateState((s) => s.copyWith(isReconnecting: true, isPaused: true));
        completer.complete(false);
        return false;
      }

      // 取消已有的连接状态监听
      await _connectionStateSubscription?.cancel();
      _connectionStateSubscription = null;

      // 清理旧客户端（await：保证旧 managed PTY / TUI
      // 关闭之前不会用新客户端启动，Codex B3）。
      await _client?.dispose();
      _client = _clientFactory()..setMaintenanceEnabled(_maintenanceEnabled);

      // 监听连接状态流（加快断线检测）
      _connectionStateSubscription = _client!.connectionStateStream.listen(
        _onConnectionStateChanged,
      );

      await _client!.connect(
        host: _lastConnection!.host,
        port: _lastConnection!.port,
        username: _lastConnection!.username,
        options: _lastOptions!,
        l10n: _l10n,
      );

      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.connected,
          isReconnecting: false,
          isPaused: false,
          reconnectAttempt: 0,
          error: null,
          nextRetryAt: null,
        ),
      );

      // 重连成功回调
      onReconnectSuccess?.call();

      completer.complete(true);
      return true;
    } catch (e) {
      // 重连失败，安排下一次尝试
      _updateState(
        (s) => s.copyWith(
          connectionState: SshConnectionState.error,
          error: _l10n.sshReconnectFailed(readableErrorText(e) ?? e.toString()),
        ),
      );

      // 自动安排下一次尝试（无限重试时）
      if (_shouldScheduleNextAttempt()) {
        // 异步安排下一次重连
        Future.microtask(() => _requestReconnect());
      }

      completer.complete(false);
      return false;
    } finally {
      _reconnectInFlight = false;
      _reconnectInFlightResult = null;
    }
  }

  /// 检查连接是否活跃
  bool checkConnection() {
    return _client != null && _client!.isConnected;
  }

  /// 断开（从取消连接状态监听开始）
  Future<void> disconnect() async {
    // 取消连接状态监听
    await _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;

    // 停止前台服务
    await _stopForeground();

    await _client?.disconnect();
    _client = null;
    _updateState(
      (s) => s.copyWith(
        connectionState: SshConnectionState.disconnected,
        error: null,
        sessionTitle: null,
        isReconnecting: false,
        isPaused: false,
        reconnectAttempt: 0,
        nextRetryAt: null,
        isNotificationPermissionDenied: false,
      ),
    );
  }

  /// 发送数据
  void write(String data) {
    _client?.write(data);
  }

  /// 修改终端尺寸
  void resize(int cols, int rows) {
    _client?.resize(cols, rows);
  }

  /// onDispose 用的清理（连接状态监听、客户端）
  void dispose() {
    _connectionStateSubscription?.cancel();
    _client?.dispose();
  }
}
