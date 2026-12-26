import '../../l10n/app_localizations.dart' show AppLocalizations;
import '../../providers/connection_provider.dart' show Connection;
import '../../services/herdr/herdr_adapter.dart' show HerdrAdapter;
import '../../services/herdr/herdr_models.dart' show HerdrSnapshot;
import '../../services/keychain/secure_storage.dart' show SecureStorageService;
import '../../services/ssh/ssh_authentication_error.dart'
    show SshAuthenticationError;
import '../../services/ssh/ssh_client.dart' show SshClient;
import '../../services/ssh/ssh_models.dart' show SshConnectOptions;
import '../../services/ssh/ssh_proxy_options_resolver.dart'
    show SshProxyOptionsResolver;
import '../../services/tmux/ssh_tmux_command_executor.dart';
import '../../services/tmux/tmux_facade.dart' show tmuxFacade;
import '../../services/tmux/tmux_models.dart' show TmuxSession;

/// 承担连接卡片 session/workspace 操作的协作对象。
///
/// 在协议层执行 SSH 连接、snapshot/listSessions 获取、kill/close/create 等 mutation。
/// **不依赖 ref**（用返回值给出结果，由调用方 State 骨架完成
/// 「mounted 守卫 → setState → updateSessionsFromDomain」）。
/// l10n 不用于「host、username 等的显示」，而是为了生成 SSH 认证错误的
/// 文案，通过参数传入。
///
/// 各方法的返回值与调用方 State 持有的原始数据（`List<TmuxSession>` /
/// `HerdrSnapshot`）形状一致。domain 转换（`toDomain` /
/// `toDomainSessions`）与 provider 同步由 State 骨架负责。
class ConnectionSessionOperations {
  /// 获取认证信息并建立 SSH 连接，返回已连接的客户端。
  ///
  /// [factory] 用于测试注入（提供时优先使用）。
  /// 跳板机由 [SshProxyOptionsResolver] 解析（MR-8 契约，
  /// 解析失败以 SshProxyConnectionError throw 传播给调用方）。
  /// keepalive 按「单连接 > 全局设置」解析（🤝3）。本类
  /// 不依赖 ref，全局设置值由调用方通过 [globalKeepAliveTimeoutSeconds]
  /// 注入（未注入时只用单连接配置，null 表示 transport 自动方式）。
  Future<SshClient> connect({
    required Connection connection,
    Future<SshClient> Function(Connection connection)? factory,
    required AppLocalizations l10n,
    int? globalKeepAliveTimeoutSeconds,
  }) async {
    if (factory != null) return factory(connection);
    final storage = SecureStorageService();
    final proxyOptions = await const SshProxyOptionsResolver().resolve(
      connection.proxy,
      connectionId: connection.id,
      targetHost: connection.host,
      targetPort: connection.port,
      l10n: l10n,
    );
    final keepAliveTimeoutSeconds =
        connection.keepAliveTimeoutSeconds ?? globalKeepAliveTimeoutSeconds;
    SshConnectOptions options;
    if (connection.authMethod == 'key' && connection.keyId != null) {
      final privateKey = await storage.getPrivateKey(connection.keyId!);
      if (privateKey == null) {
        throw SshAuthenticationError(l10n.connPrivateKeyUnreadable);
      }
      final passphrase = await storage.getPassphrase(connection.keyId!);
      options = SshConnectOptions(
        privateKey: privateKey,
        passphrase: passphrase,
        multiplexer: connection.multiplexer,
        proxy: proxyOptions,
        keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
      );
    } else {
      final password = await storage.getPassword(connection.id);
      options = SshConnectOptions(
        password: password,
        multiplexer: connection.multiplexer,
        proxy: proxyOptions,
        keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
      );
    }
    final sshClient = SshClient();
    await sshClient.connect(
      host: connection.host,
      port: connection.port,
      username: connection.username,
      options: options,
      lightweight: true,
      l10n: l10n,
    );
    return sshClient;
  }

  /// tmux：获取 session 列表（`list-sessions`）。
  Future<List<TmuxSession>> fetchTmuxSessions(SshClient client) async {
    return tmuxFacade.listSessions(client.tmuxExecutor);
  }

  /// herdr：获取全层级快照。
  Future<HerdrSnapshot> fetchHerdrSnapshot(SshClient client) async {
    return HerdrAdapter(client).snapshot();
  }

  /// tmux：执行 `kill-session`，并在同一连接上重新获取列表。
  ///
  /// kill → reload 的 await 顺序（同一连接性）由连接测试固定，
  /// 因此不使用 `unawaited`，按该顺序逐个 await。
  Future<List<TmuxSession>> killSessionAndReload(
    SshClient client,
    String sessionName,
  ) async {
    await tmuxFacade.killSession(client.tmuxExecutor, sessionName);
    return fetchTmuxSessions(client);
  }

  /// herdr：关闭 workspace，并在关闭后重新获取列表快照。
  ///
  /// workspace 内的所有 tab / pane 会连锁结束，因此确认对话框
  /// 由调用方 State 显示（本方法只负责 close → snapshot 的顺序）。
  Future<HerdrSnapshot> closeWorkspace(
    SshClient client,
    String workspaceId,
  ) async {
    final adapter = HerdrAdapter(client);
    await adapter.workspaceClose(workspaceId);
    return adapter.snapshot();
  }

  /// herdr：创建 workspace，并在创建后重新获取列表快照。
  Future<HerdrSnapshot> createWorkspace(SshClient client, String label) async {
    final adapter = HerdrAdapter(client);
    await adapter.workspaceCreate(label: label);
    return adapter.snapshot();
  }
}
