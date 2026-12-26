import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import '../command/command_request.dart';
import '../command/command_result.dart';
import '../connection_error.dart';
import '../tmux/tmux_backend.dart';
import 'persistent_shell.dart';
import 'ssh_authentication_error.dart';
import 'ssh_command_executor.dart';
import 'ssh_connection_state.dart';
import 'ssh_connection_state_controller.dart';
import 'ssh_connector.dart';
import 'ssh_event_broker.dart';
import 'ssh_interactive_shell.dart';
import 'ssh_keep_alive.dart';
import 'ssh_managed_pty.dart';
import 'ssh_models.dart';
import 'ssh_proxy_connection_error.dart';
import 'ssh_proxy_tunneler.dart';
import 'ssh_resource_manager.dart';
import 'ssh_sftp.dart';
import 'ssh_shell_manager.dart';

export '../connection_error.dart';
export 'ssh_authentication_error.dart';
export 'ssh_connection_state.dart';
export 'ssh_factory.dart';
export 'ssh_managed_pty.dart';
export 'ssh_models.dart';

// inventory: SSH-019
/// SSH 客户端
///
/// 封装 dartssh2 并管理 SSH 连接。
///
/// 实现 [BackendAdapter]（兼容名 [TmuxBackend]），backend 层
/// 只依赖抽象而非具体类型。
///
/// composition root：只负责把公开 API（BackendAdapter 面）接线给所有者/协作者。
/// 状态、事件、资源分别由
/// [SshConnectionStateController] / [SshEventBroker] / [SshResourceManager]
/// 唯一持有，协作者之间只通过本类接线的闭包耦合
/// （无相互引用，依赖单向）。
class SshClient implements BackendAdapter {
  final Future<({SSHSocket socket, SSHClient client})> Function(
    String host,
    int port,
    String username,
    SshConnectOptions options,
    void Function() onAuthenticated,
    Future<bool> Function(String type, Uint8List fingerprint) onVerifyHostKey,
  )?
  _connectionFactory;
  final Future<PersistentShell?> Function(SSHClient client)?
  _persistentShellFactory;
  final Timer Function(Duration duration, void Function() callback)
  _timerFactory;

  /// 本地化字符串（由 [connect] 的 [l10n] 参数设置。为 null 时回退到英文）。
  ///
  /// 由于通过 `l10n` 闭包（`() => _l10n`）注入给所有协作者，
  /// 只要在 connect() 中更新，所有协作者的错误文案都会跟随。
  AppLocalizations? _l10n;

  /// 连接时使用的选项
  // inventory: SSH-020
  SshConnectOptions? _connectOptions;

  /// 连接状态的唯一所有者。
  late final SshConnectionStateController _stateController;

  /// 事件分发的唯一所有者。
  late final SshEventBroker _eventBroker;

  /// 资源生命周期的唯一所有者。
  late final SshResourceManager _resourceManager;

  /// 连接建立者。
  late final SshConnector _connector;

  /// 两条持久 shell 的创建与重启。
  late final SshShellManager _shellManager;

  /// 命令执行（_execLock 所有者）。
  late final SshCommandExecutor _executor;

  /// Keep-alive（计数器所有者）。
  late final SshKeepAlive _keepAlive;
  bool _maintenanceEnabled = true;

  void setMaintenanceEnabled(bool enabled) {
    if (_maintenanceEnabled == enabled) return;
    _maintenanceEnabled = enabled;
    if (enabled && isConnected) {
      _keepAlive.start();
    } else {
      _keepAlive.stop();
    }
  }

  /// Validate an idle socket on foreground return instead of trusting its flag.
  ///
  /// 用专用 exec 通道执行一次（不与轮询用的持久 shell 竞争）。
  /// 对端无声消失的连接（NAT 超时、后台冻结）若经由 shell，
  /// 会走「shell timeout → ephemeral 回退」，等待时间翻倍，
  /// 因此一开始就只用 ephemeral 验证。
  static const int verifyTimeoutSeconds = 5;

  Future<bool> verifyConnection() async {
    if (!isConnected) return false;
    try {
      await _executor.execute(
        const CommandRequest(
          command: 'echo ping',
          transport: CommandTransportPreference.ephemeralOnly,
          output: CommandOutputRequirement.outputOnly,
          timeout: Duration(seconds: verifyTimeoutSeconds),
        ),
      );
      return isConnected;
    } catch (_) {
      return false;
    }
  }

  /// 是否正因用户操作（disconnect / dispose）而断开。
  ///
  /// 用于避免把传输层 close 检测（[_onTransportClosed]）误认为
  /// 「非预期断开」的守卫。
  bool _closing = false;

  /// 传输层已关闭（对端 close / RST / 传输层错误）。
  ///
  /// dartssh2 只会丢弃 channel 而不改变连接状态，放任不管的话
  /// 会一直保持「已连接」直到 keep-alive 连续失败（数十秒）。
  /// 因此在仍连接时就在这里解除，并立即交给 orchestrator 的断线检测。
  void _onTransportClosed() {
    if (_closing || _stateController.state != SshConnectionState.connected) {
      return;
    }
    _stateController.transition(SshConnectionState.disconnected);
  }

  /// 交互式 shell。
  late final SshInteractiveShell _interactiveShell;

  /// SFTP 缓存管理。
  late final SshSftpAccess _sftp;

  /// 输入 shell 重启时调用的回调。
  /// 供 Tmux 侧重新设置 restore trap 使用。
  void Function()? onInputShellRebooted;

  SshClient({
    Future<({SSHSocket socket, SSHClient client})> Function(
      String host,
      int port,
      String username,
      SshConnectOptions options,
      void Function() onAuthenticated,
      Future<bool> Function(String type, Uint8List fingerprint) onVerifyHostKey,
    )?
    connectionFactory,
    Future<PersistentShell?> Function(SSHClient client)? persistentShellFactory,
    Timer Function(Duration duration, void Function() callback)? timerFactory,
    SshProxyTunneler? proxyTunneler,
  }) : _connectionFactory = connectionFactory,
       _persistentShellFactory = persistentShellFactory,
       _timerFactory = timerFactory ?? Timer.new {
    _stateController = SshConnectionStateController();
    _eventBroker = SshEventBroker();
    _resourceManager = SshResourceManager();
    _connector = SshConnector(
      connectionFactory: _connectionFactory,
      l10n: () => _l10n,
      setLastError: _setLastError,
      tunneler: proxyTunneler,
    );
    _shellManager = SshShellManager(
      client: () => _resourceManager.client,
      isConnected: () => isConnected,
      pollingShell: () => _resourceManager.persistentShell,
      inputShell: () => _resourceManager.inputShell,
      persistentShellFactory: _persistentShellFactory,
      l10n: () => _l10n,
      attachPollingShell: _resourceManager.attachPollingShell,
      attachInputShell: _resourceManager.attachInputShell,
      onInputShellRebooted: () => onInputShellRebooted,
    );
    _executor = SshCommandExecutor(
      l10n: () => _l10n,
      isConnected: () => isConnected,
      client: () => _resourceManager.client,
      pollingShell: () => _resourceManager.persistentShell,
      restartPollingShell: () => _shellManager.restartPolling(),
    );
    _keepAlive = SshKeepAlive(
      timerFactory: _timerFactory,
      probe: () => _executor.execute(
        // 🤝3：probe 超时引用连接时解析出的实例值
        // （未连接/未设置时默认为 10 秒 = 与原有 static const 相同）。
        CommandRequest(
          command: 'echo ping',
          transport: CommandTransportPreference.persistentPreferred,
          output: CommandOutputRequirement.outputOnly,
          timeout: Duration(seconds: _keepAlive.keepAliveProbeTimeoutSeconds),
        ),
      ),
      onDead: _onKeepAliveDead,
      isConnected: () => isConnected,
      client: () => _resourceManager.client,
      l10n: () => _l10n,
    );
    _interactiveShell = SshInteractiveShell(
      l10n: () => _l10n,
      isConnected: () => isConnected,
      client: () => _resourceManager.client,
      session: () => _resourceManager.session,
      attachSession: _resourceManager.attachSession,
      setLastError: _setLastError,
      onData: _eventBroker.onData,
      onError: _eventBroker.onError,
      onDone: _onShellDone,
    );
    _sftp = SshSftpAccess(
      l10n: () => _l10n,
      isConnected: () => isConnected,
      client: () => _resourceManager.client,
      cachedSftp: () => _resourceManager.cachedSftp,
      setCachedSftp: _resourceManager.attachCachedSftp,
    );
  }

  /// lastError 的写入（注入给协作者的闭包实体）。
  void _setLastError(String? value) => _stateController.lastError = value;

  /// keep-alive 失败达到阈值时的状态迁移与事件触发
  /// （相当于 HEAD `_sendKeepAlive` 的最后一个分支）。
  void _onKeepAliveDead(String message) {
    _stateController.lastError = message;
    _stateController.transition(SshConnectionState.error);
    _eventBroker.onError(SshConnectionError(message));
    _eventBroker.onClose();
  }

  /// 交互式 shell 结束时的状态迁移与事件触发
  /// （相当于 HEAD `_handleDone`，不发出 stream）。
  void _onShellDone() {
    _stateController.setState(SshConnectionState.disconnected);
    _eventBroker.onClose();
  }

  // inventory: LEGACY-0138
  /// 连接时使用的选项
  SshConnectOptions? get connectOptions => _connectOptions;

  /// 用户在连接设置中指定的可执行文件路径。
  @override
  // inventory: SSH-NEW-001
  String? get userExecutablePath =>
      _connectOptions?.multiplexer?.executablePath;

  /// 输入专用的持久 shell
  @override
  // inventory: LEGACY-0140
  TmuxInputTransport? get inputTransport => _resourceManager.inputShell;

  /// 重启输入专用 shell。
  @override
  // inventory: LEGACY-0141
  Future<void> restartInputTransport() => restartInputShell();

  /// 输入 shell 重启时调用的回调。
  /// 供 Tmux 侧重新设置 restore trap 使用。
  @override
  // inventory: LEGACY-0142
  void Function()? get onInputTransportRebooted => onInputShellRebooted;

  @override
  set onInputTransportRebooted(void Function()? value) {
    onInputShellRebooted = value;
  }

  // inventory: LEGACY-0143
  /// 轮询用的持久 shell
  PersistentShell? get persistentShell => _resourceManager.persistentShell;

  // inventory: LEGACY-0144
  /// 输入专用的持久 shell
  PersistentShell? get inputShell => _resourceManager.inputShell;

  /// 连接状态流（供外部监听）
  // inventory: SSH-024
  // inventory: LEGACY-0145
  Stream<SshConnectionState> get connectionStateStream =>
      _stateController.connectionStateStream;

  // inventory: SSH-021
  // inventory: LEGACY-0146
  /// 当前连接状态
  SshConnectionState get state => _stateController.state;

  /// 是否已连接
  // inventory: SSH-022
  @override
  // inventory: LEGACY-0147
  bool get isConnected => state == SshConnectionState.connected;

  // inventory: SSH-023
  // inventory: LEGACY-0148
  /// 最后的错误消息
  String? get lastError => _stateController.lastError;

  /// 连接时解析出的 keepalive probe 超时（秒、🤝3）。
  ///
  /// probe 闭包用于 CommandRequest timeout 的当前值
  ///（供测试观察的公开 getter）。未连接时为默认值 10。
  int get keepAliveProbeTimeoutSeconds =>
      _keepAlive.keepAliveProbeTimeoutSeconds;

  // inventory: SSH-025
  // inventory: LEGACY-0149
  /// 获取 SFTP 客户端（带缓存，详见 [SshSftpAccess.openSftp]）。
  Future<SftpClient> openSftp() => _sftp.openSftp();

  // inventory: SSH-026
  // inventory: LEGACY-0150
  /// 建立 SSH 连接。连接部分委托给 [SshConnector]，资源注册委托给
  /// [SshResourceManager]。
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    bool lightweight = false,
    AppLocalizations? l10n,
  }) async {
    // 保存本地化字符串（为 null 时回退到英文，兼容测试）。
    _l10n = l10n;

    // 校验
    // inventory: SSH-LIFE-016
    _connector.validateConnectionParams(host, port, username, options);

    _closing = false;
    _stateController.setState(SshConnectionState.connecting);
    _stateController.lastError = null;

    try {
      final connection = await _connector.connect(
        host: host,
        port: port,
        username: username,
        options: options,
        onAuthenticated: _onAuthenticated,
      );
      _resourceManager.attachConnection(
        socket: connection.socket,
        client: connection.client,
      );
      // M5：jump clients 也在与 attachConnection 相同的位置（等待认证之前）注册。
      // 这样 target 认证失败时，_cleanup → disposeAll 也能关闭 jump。
      _resourceManager.attachJumpClients(connection.jumpClients);

      // 检测传输层 close 并解除已连接状态（[_onTransportClosed]）。
      unawaited(
        _resourceManager.client!.done.then(
          (_) => _onTransportClosed(),
          onError: (Object _) => _onTransportClosed(),
        ),
      );

      // 🤝3：在开始 keepalive 之前解析并应用 probe 超时
      //（options.keepAliveTimeoutSeconds 是 UI 按「单连接 > 全局设置」
      // 解析出的覆盖值。为 null 时用自动方式（有 proxy：10 + hops × 5 /
      // 无：10））。直连或未设置时仍为 10 秒 = 现有行为完全不变。
      _keepAlive.keepAliveProbeTimeoutSeconds =
          SshKeepAlive.resolveKeepAliveTimeoutSeconds(
            perConnection: options.keepAliveTimeoutSeconds,
            proxy: options.proxy,
          );

      // 等待认证完成
      await _resourceManager.client!.authenticated;

      // 从旧格式保存值迁移：仅在认证成功时以规范格式保存
      // （认证失败时不更新 = 无问题则更新为 SHA256）。
      await _connector.applyPendingMigrationOnAuthenticated();

      _stateController.setState(SshConnectionState.connected);
      _stateController.emit();

      // 保存连接选项（backend 侧通过 userExecutablePath 获取）
      _connectOptions = options;

      // 用于批量命令执行的轻量连接会跳过轮询用 shell 与 keep-alive。
      // execWithExitCode 使用专用通道，不需要持久 shell。
      if (!lightweight) {
        // 启动持久 shell（轮询用）
        // inventory: SSH-LIFE-001
        await _shellManager.startShells();
        // 启动 Keep-alive
        // inventory: SSH-LIFE-008
        if (_maintenanceEnabled) _keepAlive.start();
      }
    } on SshProxyConnectionError catch (e) {
      // 跳板路径错误直接显示带 hop 坐标、已本地化的消息
      // （把 wrap 前的消息写入 lastError，避免丢失 hop 坐标）。
      _stateController.setState(SshConnectionState.error);
      _stateController.lastError = e.message;
      await _cleanup();
      rethrow;
    } on SocketException catch (e) {
      // 审计项 3：原因（如 Connection refused）在 osError 里，message 可能只是
      // 笼统的一句话，优先取 osError 的原因。
      final reason = e.osError?.message ?? e.message;
      _stateController.setState(SshConnectionState.error);
      _stateController.lastError =
          _l10n?.connTestConnectionFailed(reason) ??
          'Connection failed: $reason';
      // inventory: SSH-LIFE-020
      await _cleanup();
      throw SshConnectionError(_stateController.lastError!, e);
    } on SSHAuthFailError catch (e) {
      _stateController.setState(SshConnectionState.error);
      _stateController.lastError =
          _l10n?.connTestAuthFailed(e.message) ??
          'Authentication failed: ${e.message}';
      await _cleanup();
      throw SshAuthenticationError(_stateController.lastError!, e);
    } catch (e) {
      // 审计项 3 之二：主机密钥与已保存的不一致时，connector 写入的已是完整的
      // 本地化提示，原样抛出，不再套"连接失败："。
      if (_connector.hostKeyChanged) {
        _stateController.setState(SshConnectionState.error);
        await _cleanup();
        throw SshHostKeyChangedError(_stateController.lastError!, e);
      }
      // 审计项 3：去掉类名，避免它留在文案中间。
      final reason = readableErrorText(e) ?? e.toString();
      _stateController.setState(SshConnectionState.error);
      _stateController.lastError =
          _l10n?.connTestConnectionFailed(reason) ??
          'Connection failed: $reason';
      await _cleanup();
      throw SshConnectionError(_stateController.lastError!, e);
    }
  }

  void _onAuthenticated() {}

  // inventory: SSH-027
  // inventory: LEGACY-0151
  /// 断开连接
  Future<void> disconnect() async {
    _closing = true;
    await _cleanup();
    // inventory: SSH-LIFE-019
    _stateController.transition(SshConnectionState.disconnected);
    _eventBroker.onClose();
  }

  /// 清理资源（停止 keep-alive + 释放资源）
  Future<void> _cleanup() async {
    // 停止 Keep-alive
    // inventory: SSH-LIFE-010
    _keepAlive.stop();
    await _resourceManager.disposeAll();
  }

  // inventory: SSH-028
  // inventory: LEGACY-0152
  /// 重启持久 shell
  Future<void> restartPersistentShell() => _shellManager.restartPolling();

  // inventory: SSH-LIFE-003
  // inventory: LEGACY-0153
  /// 重启输入专用 shell（发送失败时用于自我恢复）。
  Future<void> restartInputShell() => _shellManager.restartInput();

  // tmux 特有的按键发送、restore trap 与恢复由 Tmux 侧的 SshTmuxCommandExecutor 负责。

  // inventory: SSH-037
  // inventory: LEGACY-0154
  /// 启动交互式 shell
  ///
  /// [options] shell 选项
  Future<void> startShell([ShellOptions options = const ShellOptions()]) =>
      _interactiveShell.startShell(options);

  /// 向 shell 写入数据
  ///
  /// [data] 发送的数据（字符串）
  // inventory: SSH-038
  @override
  // inventory: LEGACY-0155
  void write(String data) => _interactiveShell.write(data);

  // inventory: SSH-039
  // inventory: LEGACY-0156
  /// 向 shell 写入字节数据
  ///
  /// [data] 发送的数据（字节）
  void writeBytes(Uint8List data) => _interactiveShell.writeBytes(data);

  // inventory: SSH-040
  // inventory: LEGACY-0157
  /// 修改终端尺寸
  ///
  /// [cols] 列数
  /// [rows] 行数
  void resize(int cols, int rows) => _interactiveShell.resize(cols, rows);

  /// 通用命令执行（实现 [CommandExecutor]，详见 [SshCommandExecutor.execute]）。
  @override
  Future<CommandResult> execute(CommandRequest request) =>
      _executor.execute(request);

  // inventory: SSH-035
  // inventory: LEGACY-0160
  /// 设置事件处理器
  void setEventHandlers(SshEvents events) =>
      _eventBroker.setEventHandlers(events);

  // inventory: SSH-036
  // inventory: LEGACY-0161
  /// 更新事件处理器
  void updateEventHandlers({
    void Function(Uint8List data)? onData,
    void Function()? onClose,
    void Function(Object error)? onError,
  }) {
    _eventBroker.updateEventHandlers(
      onData: onData,
      onClose: onClose,
      onError: onError,
    );
  }

  // inventory: SSH-041
  // inventory: LEGACY-0162
  /// 释放资源
  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
  }

  // inventory: SSH-042
  /// 以 PTY 启动 [command]，并开始一个管理其生命周期的 managed process
  /// （用于 hidden herdr TUI 宿主）。重复 start 时会先 close 既有 managed session
  /// 再启动（防止泄漏）。
  Future<ManagedPtyProcess> startManagedPty(
    String command, {
    required int cols,
    required int rows,
  }) async {
    if (!isConnected || _resourceManager.client == null) {
      throw SshConnectionError(_l10n?.sshNotConnected ?? 'Not connected');
    }
    // 重复 start：先 close 既有 managed session（防止 channel 泄漏）。
    final previous = _resourceManager.takeManagedPty();
    if (previous != null) {
      await previous.close();
    }
    final session = await _resourceManager.client!.execute(
      command,
      pty: SSHPtyConfig(type: 'xterm-256color', width: cols, height: rows),
    );
    final process = ManagedPtyProcess(session);
    _resourceManager.attachManagedPty(process);
    return process;
  }
}
