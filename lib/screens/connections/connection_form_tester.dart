import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../services/backend/backend_type.dart';
import '../../services/backend/multiplexer_config.dart';
import '../../services/command/command_request.dart';
import '../../services/connection/proxy_config.dart' show ProxyConfig;
import '../../services/herdr/herdr_adapter.dart';
import '../../services/herdr/herdr_commands.dart';
import '../../services/keychain/secure_storage.dart';
import '../../services/ssh/ssh_client.dart';
import '../../services/ssh/ssh_proxy_connection_error.dart';
import '../../services/tmux/commands/session_commands.dart';
import '../../services/tmux/ssh_tmux_command_executor.dart';
import '../../services/tmux/tmux_version.dart';
import 'connection_form_values.dart';

/// [ConnectionFormScreen] 连接测试使用的 [SshClient] 工厂。
///
/// 以 Provider 形式公开，便于测试时注入 fake client。
/// 定义移到了本文件，原文件（connection_form_screen.dart）通过
/// re-export 从同一路径继续导出。
final connectionFormSshClientFactoryProvider = Provider<SshClient Function()>(
  (ref) => createSshClient,
);

/// 连接测试的结果。
class ConnectionTestResult {
  const ConnectionTestResult({
    this.errorMessage,
    this.tmuxInstalled = false,
    this.tmuxWarning,
    this.herdrReady = false,
    this.herdrWarning,
  });

  /// 致命错误（认证失败、连接失败或其他异常）的展示文案。
  /// 非 null 时不再做成功/警告判定。
  final String? errorMessage;

  /// tmux 检测结果（仅当 [errorMessage] 为 null 时有意义）。
  final bool tmuxInstalled;
  final String? tmuxWarning;

  /// herdr preflight 结果（仅当 [errorMessage] 为 null 时有意义）。
  final bool herdrReady;
  final String? herdrWarning;
}

/// 执行 SSH 连接测试（准备凭据、connect、herdr preflight /
/// tmux 版本检测、错误分类与文案组装）。
///
/// 不依赖 Riverpod，[SshClient] 工厂、输入值与 l10n 均由
/// 调用方（[ConnectionFormScreen] 的 State）注入。
///
/// 跳板机参数不经过 resolver，而是直接从表单值构建 [SshProxyOptions]
/// （MR-3：使保存前尚未落盘的跳板机密码也能测试）。
/// 测试覆盖整条跳板链（🤝4：跳板不通则测试失败）。
class ConnectionTester {
  const ConnectionTester();

  Future<ConnectionTestResult> run({
    required SshClient Function() sshClientFactory,
    required ConnectionFormValues values,
    required AppLocalizations l10n,

    /// 正在编辑的连接 ID（新建时为 null）。
    ///
    /// hop 密码留空时回退到已保存的密码键
    /// （避免编辑时要求用户重复输入）。
    /// 编辑时密码栏留空，同样回退到安全存储里已保存的密码。
    String? connectionId,

    /// keepalive 全局设置（单连接表单留空时的回退值）。
    int? globalKeepAliveTimeoutSeconds,
  }) async {
    String? errorMessage;
    bool tmuxInstalled = false;
    String? tmuxWarning;
    bool herdrReady = false;
    String? herdrWarning;

    SshClient? sshClient;

    try {
      // 直接根据表单值与目标机坐标构建跳板机配置
      // （MR-3：绕过 resolver，保存前的跳板机密码也可测试）。
      final proxy = await _buildProxyOptions(
        values,
        l10n: l10n,
        connectionId: connectionId,
      );

      // 准备认证凭据
      String? password;
      String? privateKey;
      String? passphrase;

      if (values.authMethod == 'password') {
        password = values.password;
        if (password.isEmpty && connectionId != null) {
          // 编辑时密码栏留空：回退到安全存储里已保存的密码（与保存逻辑一致）。
          password = await SecureStorageService().getPassword(connectionId);
        }
        if (password == null || password.isEmpty) {
          throw SshAuthenticationError(l10n.connPasswordRequiredForTest);
        }
      } else if (values.authMethod == 'key') {
        if (values.keyId == null) {
          throw SshAuthenticationError(l10n.connKeyRequiredForTest);
        }
        final storage = SecureStorageService();
        privateKey = await storage.getPrivateKey(values.keyId!);
        passphrase = await storage.getPassphrase(values.keyId!);
        if (privateKey == null) {
          throw SshAuthenticationError(l10n.connPrivateKeyUnreadable);
        }
      }

      // 执行 SSH 连接测试
      final customPath = values.executablePath;
      final isHerdr = values.backend == BackendType.herdr;
      sshClient = sshClientFactory();
      await sshClient.connect(
        host: values.host,
        port: values.port,
        username: values.username,
        options: SshConnectOptions(
          password: password,
          privateKey: privateKey,
          passphrase: passphrase,
          multiplexer: isHerdr
              ? MultiplexerConfig(
                  backend: BackendType.herdr,
                  executablePath: customPath,
                )
              : MultiplexerConfig.tmux(customPath),
          proxy: proxy,
          keepAliveTimeoutSeconds:
              values.keepAliveTimeoutSecondsOrNull ??
              globalKeepAliveTimeoutSeconds,
        ),
        l10n: l10n,
      );

      if (isHerdr) {
        // herdr preflight：通过 `herdr status --json` 检查协议版本（最低 17）
        try {
          final adapter = HerdrAdapter(sshClient);
          await adapter.preflight();
          herdrReady = true;
        } on HerdrProtocolMismatchException catch (e) {
          herdrReady = false;
          herdrWarning = l10n.connHerdrProtocolMismatch(
            '${e.actual}',
            '${e.supported}',
          );
        } on HerdrCommandException catch (_) {
          herdrReady = false;
          herdrWarning = customPath != null
              ? l10n.connHerdrPathNotFound(customPath)
              : l10n.connHerdrNotFound;
        } catch (e) {
          herdrReady = false;
          herdrWarning = l10n.connHerdrCheckFailed('$e');
        }
      } else {
        // SSH 连接后检测 tmux 可执行文件（能获取版本即视为可用）
        try {
          final result = await sshClient.tmuxExecutor.execute(
            CommandRequest(
              command: TmuxSessionCommands.version(),
              transport: CommandTransportPreference.ephemeralOnly,
              output: CommandOutputRequirement.separatedOutput,
            ),
          );
          if (result.exitCode != null && result.exitCode != 0) {
            tmuxInstalled = false;
            tmuxWarning = customPath != null
                ? l10n.connTmuxPathNotFound(customPath)
                : l10n.connTmuxNotFound;
          } else {
            final version = TmuxVersionInfo.parse(result.stdout);
            if (version != null) {
              tmuxInstalled = true;
            } else {
              tmuxInstalled = false;
              tmuxWarning = l10n.connTmuxVersionUnrecognized;
            }
          }
        } on SshConnectionError catch (_) {
          tmuxInstalled = false;
          tmuxWarning = customPath != null
              ? l10n.connTmuxPathNotFound(customPath)
              : l10n.connTmuxNotFound;
        } catch (e) {
          tmuxInstalled = false;
          tmuxWarning = l10n.connTmuxCheckFailed('$e');
        }
      }
    } on SshProxyConnectionError catch (e) {
      // 直接展示带跳点坐标的已本地化错误消息。
      errorMessage = e.message;
    } on SshAuthenticationError catch (e) {
      // 审计项 3：SshClient.connect 已给 message 套过"认证失败："，这里不再套第二层。
      errorMessage = e.message;
    } on SshConnectionError catch (e) {
      // 同上，不再套第二层"连接失败："。
      errorMessage = e.message;
    } catch (e) {
      errorMessage = l10n.connTestError('$e');
    } finally {
      await sshClient?.dispose();
    }

    return ConnectionTestResult(
      errorMessage: errorMessage,
      tmuxInstalled: tmuxInstalled,
      tmuxWarning: tmuxWarning,
      herdrReady: herdrReady,
      herdrWarning: herdrWarning,
    );
  }

  /// 从表单值直接构建 [SshProxyOptions]（MR-3，绕过 resolver）。
  ///
  /// - hop 密码优先取表单输入，留空则回退已保存的密码键
  ///   （编辑时无需重输）。两者都没有时以
  ///   [connProxyPasswordRequiredForTest] 快速报错。
  /// - hop 密钥从现有密钥机制解析，不可用时以
  ///   [connProxyKeyMissing] 快速报错。
  /// - 转发目标使用 [values.buildProxy] 的结果（已完成 M6 归一化），
  ///   未指定时用目标机坐标补全（M3）。
  Future<SshProxyOptions?> _buildProxyOptions(
    ConnectionFormValues values, {
    required AppLocalizations l10n,
    required String? connectionId,
  }) async {
    final ProxyConfig? proxy = values.buildProxy();
    if (proxy == null) return null;

    final storage = SecureStorageService();
    final hops = <SshProxyHop>[];
    for (var i = 0; i < proxy.hops.length; i++) {
      final hop = proxy.hops[i];
      if (hop.authMethod == 'key') {
        final keyId = hop.keyId;
        final privateKey = keyId == null || keyId.isEmpty
            ? null
            : await storage.getPrivateKey(keyId);
        if (privateKey == null) {
          throw SshProxyConnectionError(
            l10n.connProxyKeyMissing(hop.host),
            null,
            i,
            hop.host,
            hop.port,
          );
        }
        final passphrase = keyId == null
            ? null
            : await storage.getPassphrase(keyId);
        hops.add(
          SshProxyHop(
            host: hop.host,
            port: hop.port,
            username: hop.username,
            privateKey: privateKey,
            passphrase: passphrase,
          ),
        );
      } else {
        var password = i < values.proxyHops.length
            ? values.proxyHops[i].passwordText
            : '';
        if (password.isEmpty && connectionId != null) {
          password = await storage.getProxyPassword(connectionId, i) ?? '';
        }
        if (password.isEmpty) {
          throw SshProxyConnectionError(
            l10n.connProxyPasswordRequiredForTest,
            null,
            i,
            hop.host,
            hop.port,
          );
        }
        hops.add(
          SshProxyHop(
            host: hop.host,
            port: hop.port,
            username: hop.username,
            password: password,
          ),
        );
      }
    }

    return SshProxyOptions(
      hops: hops,
      forwardHost: proxy.forwardHost ?? values.host,
      forwardPort: proxy.forwardPort ?? values.port,
    );
  }
}
