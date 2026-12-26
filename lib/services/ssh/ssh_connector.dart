import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import '../connection_error.dart';
import '../connection/proxy_config.dart';
import '../keychain/secure_storage.dart';
import 'ssh_authentication_error.dart';
import 'ssh_models.dart';
import 'ssh_proxy_tunneler.dart';

/// 建立 SSH 连接的执行器。
///
/// 执行 socket 连接、认证方式选择、主机密钥校验、私钥解析与指纹格式迁移，
/// 创建并返回 SSHClient / SSHSocket。返回结果后，挂载登记（attach）由门面
/// 调用 [SshResourceManager] 完成。当 `options.proxy != null` 时，socket 创建
/// 委托给 [SshProxyTunneler]（目标 SSHClient 的组装无论哪条路径都由本类负责）。
class SshConnector {
  SshConnector({
    required this.connectionFactory,
    required this.l10n,
    required this.setLastError,
    SshProxyTunneler? tunneler,
    this.socketDialer = SSHSocket.connect,
  }) : _tunneler =
           tunneler ?? SshProxyTunneler(l10n: l10n, socketDialer: socketDialer);

  /// 外部注入的连接建立函数（测试用）。
  ///
  /// **类型契约不变**（Issue #56 起不再扩展）：factory 的语义是「整体替换
  /// 包含拨号过程的连接流程」，因此不包含跳板链，返回的 record 统一包装为
  /// `jumpClients: const []`。
  final Future<({SSHSocket socket, SSHClient client})> Function(
    String host,
    int port,
    String username,
    SshConnectOptions options,
    void Function() onAuthenticated,
    Future<bool> Function(String type, Uint8List fingerprint) onVerifyHostKey,
  )?
  connectionFactory;

  /// 本地化字符串获取器（返回当前语言的闭包）。
  final AppLocalizations? Function() l10n;

  /// lastError 的写入回调（由门面接到 state controller）。
  final void Function(String?) setLastError;

  /// 直连路径的 socket 拨号函数（测试可注入，默认使用真实实现）。
  final SshProxySocketDialer socketDialer;

  /// 跳板链隧道的构建器（未注入时使用生产实现）。
  final SshProxyTunneler _tunneler;

  /// 等待从旧格式（MD5 hex）迁移指纹的暂存项。
  ///
  /// dartssh2 2.18.0 起，主机密钥指纹从 MD5 原始字节改为 `SHA256:<base64>`
  /// 字符串的 UTF-8 字节（BREAKING 变更）。已按旧格式保存的指纹无法直接比对，
  /// 因此对已连接过的服务器先放行，并**仅在用户认证成功后**
  /// 更新为规范格式（[applyPendingMigrationOnAuthenticated]）。
  ///
  /// 跳板机和目标机可能同时处于旧格式待迁移状态（跳板机先校验），
  /// 因此用 List 保存多项。
  List<({String host, int port, String type, String fingerprint})>?
  _pendingFingerprintMigrations;

  /// 本次 [connect] 是否拒绝了与已保存值不一致的主机密钥（见 [hostKeyChanged]）。
  bool _hostKeyChanged = false;

  /// 本次 [connect] 是否拒绝了与已保存值不一致的主机密钥。
  ///
  /// dartssh2 在拒绝后抛出的是通用的 abort 异常，只能靠这个标记判断出是
  /// 主机密钥不一致（直连目标和跳板机 hop 都会置位）。
  bool get hostKeyChanged => _hostKeyChanged;

  /// 校验连接参数（对应 HEAD 的 `SshClient._validateConnectionParams`）。
  void validateConnectionParams(
    String host,
    int port,
    String username,
    SshConnectOptions options,
  ) {
    if (host.trim().isEmpty) {
      throw SshConnectionError(l10n()?.sshHostRequired ?? 'Host is required');
    }
    if (username.trim().isEmpty) {
      throw SshConnectionError(
        l10n()?.sshUsernameRequired ?? 'Username is required',
      );
    }
    if (port < 1 || port > 65535) {
      throw SshConnectionError(
        l10n()?.sshInvalidPortNumber(port) ?? 'Invalid port number: $port',
      );
    }
    if (options.password == null && options.privateKey == null) {
      throw SshAuthenticationError(
        l10n()?.sshCredentialRequired ??
            'Either password or privateKey must be provided',
      );
    }
    _validateProxy(options.proxy);
  }

  /// 跳板链连接前参数校验（MR-7，转发目标遵循 M6）。
  ///
  /// 校验内容：hop host 非空、port 在 1..65535、username 非空、凭据存在、
  /// hops 非空、跳数不超过 [maxProxyHops]、hops 内 host:port 不重复、
  /// 若 forwardHost 非空则 forwardPort 在 1..65535。前提是运行时结构
  ///（[SshProxyOptions]）上已经带有解析好的凭据。
  void _validateProxy(SshProxyOptions? proxy) {
    if (proxy == null) return;

    final hops = proxy.hops;
    if (hops.isEmpty) {
      throw SshConnectionError('Jump host chain must not be empty');
    }
    if (hops.length > maxProxyHops) {
      throw SshConnectionError(
        l10n()?.connProxyMaxHops(maxProxyHops) ?? 'Up to $maxProxyHops hops',
      );
    }

    final seen = <String>{};
    for (final hop in hops) {
      if (hop.host.trim().isEmpty) {
        throw SshConnectionError(l10n()?.sshHostRequired ?? 'Host is required');
      }
      if (hop.port < 1 || hop.port > 65535) {
        throw SshConnectionError(
          l10n()?.sshInvalidPortNumber(hop.port) ??
              'Invalid port number: ${hop.port}',
        );
      }
      if (hop.username.trim().isEmpty) {
        throw SshConnectionError(
          l10n()?.sshUsernameRequired ?? 'Username is required',
        );
      }
      final hasCredential =
          (hop.password != null && hop.password!.isNotEmpty) ||
          (hop.privateKey != null && hop.privateKey!.isNotEmpty);
      if (!hasCredential) {
        throw SshAuthenticationError(
          l10n()?.sshCredentialRequired ??
              'Either password or privateKey must be provided',
        );
      }
      final key = '${hop.host.toLowerCase()}:${hop.port}';
      if (!seen.add(key)) {
        throw SshConnectionError(
          l10n()?.connProxyDuplicateHop(hop.host, hop.port) ??
              'Jump host ${hop.host}:${hop.port} is already in the chain',
        );
      }
    }

    // M6：仅当 forwardHost 非空时才校验 forwardPort（只填端口时忽略）。
    if (proxy.forwardHost.trim().isNotEmpty &&
        (proxy.forwardPort < 1 || proxy.forwardPort > 65535)) {
      throw SshConnectionError(
        l10n()?.sshInvalidPortNumber(proxy.forwardPort) ??
            'Invalid port number: ${proxy.forwardPort}',
      );
    }
  }

  /// 建立 SSH 连接并返回连接资源（相当于 HEAD 中 `SshClient.connect` 的连接部分）。
  ///
  /// 返回 record 在 Issue #56 中扩展了 `jumpClients`。**`connectionFactory` 的
  /// 类型契约保持不变**（factory 路径的 `jumpClients` 固定为 `const []`）。
  Future<({SSHSocket socket, SSHClient client, List<SSHClient> jumpClients})>
  connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    required void Function() onAuthenticated,
  }) async {
    // 清空上次连接的待迁移暂存项（无论成败都不带入下一次连接）
    _pendingFingerprintMigrations = null;
    _hostKeyChanged = false;

    final factory = connectionFactory;
    if (factory != null) {
      final connection = await factory(
        host,
        port,
        username,
        options,
        onAuthenticated,
        (type, fingerprint) => _onVerifyHostKey(
          host,
          port,
          type,
          fingerprint,
          acceptNewHostKeys: options.acceptNewHostKeys,
        ),
      );
      // factory 路径不含跳板链（类型契约不变，以空列表包装）
      return (
        socket: connection.socket,
        client: connection.client,
        jumpClients: const <SSHClient>[],
      );
    }

    final proxy = options.proxy;
    final SSHSocket socket;
    final List<SSHClient> jumpClients;
    if (proxy != null) {
      // 跳板路径：socket 创建委托给 tunneler
      final tunnel = await _tunneler.tunnel(
        proxy: proxy,
        options: options,
        onVerifyHostKey: (hop, type, fingerprint) => _onVerifyHostKey(
          hop.host,
          hop.port,
          type,
          fingerprint,
          acceptNewHostKeys: options.acceptNewHostKeys,
        ),
      );
      socket = tunnel.socket;
      jumpClients = tunnel.jumpClients;
    } else {
      // 直连路径：直接建立 socket 连接（常规路径）
      socket = await socketDialer(
        host,
        port,
        timeout: Duration(seconds: options.timeout),
      );
      jumpClients = const [];
    }

    try {
      final client = _buildClient(
        socket,
        username,
        options,
        onAuthenticated,
        (type, fingerprint) => _onVerifyHostKey(
          host,
          port,
          type,
          fingerprint,
          acceptNewHostKeys: options.acceptNewHostKeys,
        ),
      );
      return (socket: socket, client: client, jumpClients: jumpClients);
    } catch (e) {
      // C1：tunnel 完成到 return 之间的异常窗口。失败时若走代理路径则从后往前
      // 关闭已建立的 jump 客户端；非代理路径则关闭 socket 后 rethrow
      //（原有的 socket 泄漏缺陷也在同一窗口内，顺带一并补上）。
      for (final jump in jumpClients.reversed) {
        jump.close();
      }
      if (jumpClients.isEmpty) {
        socket.close();
      }
      rethrow;
    }
  }

  /// 按认证方式组装目标 SSHClient（同步执行，私钥解析失败直接抛出）。
  SSHClient _buildClient(
    SSHSocket socket,
    String username,
    SshConnectOptions options,
    void Function() onAuthenticated,
    Future<bool> Function(String type, Uint8List fingerprint) onVerifyHostKey,
  ) {
    // 防御握手与认证的静默挂起点：TCP 已连通但对端不返回任何数据时，
    // dartssh2 默认会无限等待 authenticated（各 hop 路径已有 per-hop 同等防护）。
    // 把拨号超时同时作为握手和认证各自的时限，超时后由 dartssh2 关闭传输层，
    // 使 authenticated 以错误完成。
    final timeout = Duration(seconds: options.timeout);
    if (options.privateKey != null) {
      // 密钥认证
      return SSHClient(
        socket,
        username: username,
        keepAliveInterval: null,
        identities: _parsePrivateKey(options.privateKey!, options.passphrase),
        // inventory: SSH-LIFE-018
        onAuthenticated: onAuthenticated,
        onVerifyHostKey: onVerifyHostKey,
        handshakeTimeout: timeout,
        authTimeout: timeout,
      );
    }
    if (options.password != null) {
      // 密码认证
      return SSHClient(
        socket,
        username: username,
        keepAliveInterval: null,
        onPasswordRequest: () => options.password!,
        onAuthenticated: onAuthenticated,
        onVerifyHostKey: onVerifyHostKey,
        handshakeTimeout: timeout,
        authTimeout: timeout,
      );
    }
    throw SshAuthenticationError('No authentication method provided');
  }

  // inventory: SSH-LIFE-017
  /// 校验主机密钥指纹。
  ///
  /// dartssh2 2.18.0 起传入的是 OpenSSH 格式 `SHA256:<base64>` 字符串的
  /// UTF-8 字节（2.18.0 BREAKING 变更：此前为 MD5 原始字节）。
  ///
  /// - 首次连接：[acceptNewHostKeys] 为 true 则接受并保存，为 false 则拒绝。
  /// - 已保存值是规范格式（带 `SHA256:` 前缀）：比对一致则接受，不一致则拒绝。
  /// - 已保存值是旧格式（MD5 hex，无 `SHA256:` 前缀）：无法直接复核，
  ///   作为有连接历史的服务器先放行，待 [connect] 中用户认证成功后
  ///   更新为规范格式（[_pendingFingerprintMigration]）。
  Future<bool> _onVerifyHostKey(
    String host,
    int port,
    String type,
    Uint8List fingerprint, {
    required bool acceptNewHostKeys,
  }) async {
    final formatted = utf8.decode(fingerprint, allowMalformed: true);

    final storage = SecureStorageService();
    final known = await storage.getHostKeyFingerprint(host, port, type);

    if (known == null) {
      if (acceptNewHostKeys) {
        await storage.saveHostKeyFingerprint(host, port, type, formatted);
        return true;
      }
      setLastError('Unknown host key: $host:$port ($type)');
      return false;
    }

    if (!known.startsWith('SHA256:')) {
      // 旧格式（MD5 hex）的已保存值，待认证成功后更新为规范格式。
      // jump 与 target 可能同时产生待迁移项，因此放入 List。
      if (acceptNewHostKeys) {
        final pending = _pendingFingerprintMigrations ??= [];
        pending.add((
          host: host,
          port: port,
          type: type,
          fingerprint: formatted,
        ));
        return true;
      }
      setLastError('Unknown host key: $host:$port ($type)');
      return false;
    }

    if (known == formatted) {
      return true;
    }

    _hostKeyChanged = true;
    setLastError(
      l10n()?.sshHostKeyChanged ??
          "The server's host key has changed. After confirming the server is "
              'trusted, go to Settings → Connection & Transfer → Clear SSH '
              'Host Keys, then try again.',
    );
    return false;
  }

  /// 解析私钥
  List<SSHKeyPair> _parsePrivateKey(String privateKey, String? passphrase) {
    try {
      // SSHKeyPair.fromPem 返回的是 List<SSHKeyPair>
      final keyPairs = SSHKeyPair.fromPem(privateKey, passphrase);
      if (keyPairs.isEmpty) {
        throw SshAuthenticationError(
          l10n()?.sshNoValidKeyInPem ?? 'No valid key found in PEM data',
        );
      }
      return keyPairs;
    } on FormatException catch (e) {
      throw SshAuthenticationError(
        l10n()?.sshInvalidPrivateKeyFormat(e.message) ??
            'Invalid private key format: ${e.message}',
      );
    } catch (e) {
      if (e is SshAuthenticationError) rethrow;
      if (passphrase == null && privateKey.contains('ENCRYPTED')) {
        throw SshAuthenticationError(
          l10n()?.sshPrivateKeyEncrypted ??
              'Private key is encrypted, passphrase required',
        );
      }
      throw SshAuthenticationError(
        l10n()?.sshParsePrivateKeyFailed(e.toString()) ??
            'Failed to parse private key: $e',
      );
    }
  }

  /// 用户认证成功后将旧格式保存的指纹更新为规范格式
  ///（相当于 HEAD 在 `SshClient.connect` 内应用的迁移，待迁移项可能有多条）。
  Future<void> applyPendingMigrationOnAuthenticated() async {
    final pending = _pendingFingerprintMigrations;
    _pendingFingerprintMigrations = null;
    final storage = SecureStorageService();
    for (final item
        in pending ??
            const <
              ({String host, int port, String type, String fingerprint})
            >[]) {
      await storage.saveHostKeyFingerprint(
        item.host,
        item.port,
        item.type,
        item.fingerprint,
      );
    }
  }
}
