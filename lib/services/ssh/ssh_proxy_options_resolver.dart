import '../../l10n/app_localizations.dart';
import '../connection/proxy_config.dart';
import '../keychain/secure_storage.dart';
import 'ssh_models.dart';
import 'ssh_proxy_connection_error.dart';

/// 将已保存连接中的跳板机配置（[ProxyConfig]）解析为运行时结构
///（[SshProxyOptions]）的解析器（供已保存连接的 ①②③ 路径使用）。
///
/// MR-8 约定：
/// - 仅在 [proxy] == null（直连）时返回 `null`。
/// - 解析失败（密码未保存或密钥不可用）立即抛出带跳点坐标的
///   [SshProxyConnectionError]（fail-fast，不返回只解析了一半的 options）。
///
/// 运行时结构只携带从存储中解析出的明文认证凭据（不把存储层的 keyId
/// 命名规则泄漏给传输层）。连接测试（④ 路径）绕过 resolver，直接从表单值
/// 构建（MR-3：未保存的跳板机密码也能测试）。
class SshProxyOptionsResolver {
  const SshProxyOptionsResolver();

  /// 将 [proxy] 解析为运行时结构。
  ///
  /// [targetHost] / [targetPort] 是目标机（`Connection.host` / `port`）的坐标，
  /// 在未指定转发目标时用于填充 [SshProxyOptions.forwardHost] / [forwardPort]
  ///（M3：运行时结构的转发目标恒为非 null）。
  ///
  /// 转发目标归一化（M6）：[ProxyConfig.forwardHost] 为空串视为未指定；
  /// forwardHost 未指定时若只填了 [ProxyConfig.forwardPort]，则忽略端口并使用
  /// [targetPort]（没有目标主机的转发端口没有意义）。
  Future<SshProxyOptions?> resolve(
    ProxyConfig? proxy, {
    required String connectionId,
    required String targetHost,
    required int targetPort,
    required AppLocalizations l10n,
  }) async {
    if (proxy == null) return null;

    final storage = SecureStorageService();
    final resolvedHops = <SshProxyHop>[];
    for (var i = 0; i < proxy.hops.length; i++) {
      final hop = proxy.hops[i];
      if (hop.authMethod == 'key') {
        resolvedHops.add(await _resolveKeyHop(storage, hop, i, l10n));
      } else {
        resolvedHops.add(
          await _resolvePasswordHop(storage, hop, i, connectionId, l10n),
        );
      }
    }

    return SshProxyOptions(
      hops: resolvedHops,
      forwardHost: _resolvedForwardHost(proxy, targetHost),
      forwardPort: _resolvedForwardPort(proxy, targetPort),
    );
  }

  Future<SshProxyHop> _resolvePasswordHop(
    SecureStorageService storage,
    ProxyHop hop,
    int hopIndex,
    String connectionId,
    AppLocalizations l10n,
  ) async {
    final password = await storage.getProxyPassword(connectionId, hopIndex);
    if (password == null || password.isEmpty) {
      throw _hopError(l10n.connProxyCredentialMissing(hop.host), hopIndex, hop);
    }
    return SshProxyHop(
      host: hop.host,
      port: hop.port,
      username: hop.username,
      password: password,
    );
  }

  Future<SshProxyHop> _resolveKeyHop(
    SecureStorageService storage,
    ProxyHop hop,
    int hopIndex,
    AppLocalizations l10n,
  ) async {
    final keyId = hop.keyId;
    final privateKey = keyId == null || keyId.isEmpty
        ? null
        : await storage.getPrivateKey(keyId);
    if (privateKey == null) {
      throw _hopError(l10n.connProxyKeyMissing(hop.host), hopIndex, hop);
    }
    final passphrase = keyId == null
        ? null
        : await storage.getPassphrase(keyId);
    return SshProxyHop(
      host: hop.host,
      port: hop.port,
      username: hop.username,
      privateKey: privateKey,
      passphrase: passphrase,
    );
  }

  SshProxyConnectionError _hopError(
    String message,
    int hopIndex,
    ProxyHop hop,
  ) {
    return SshProxyConnectionError(message, null, hopIndex, hop.host, hop.port);
  }

  String _resolvedForwardHost(ProxyConfig proxy, String targetHost) {
    final explicit = proxy.forwardHost?.trim();
    if (explicit == null || explicit.isEmpty) {
      return targetHost;
    }
    return explicit;
  }

  int _resolvedForwardPort(ProxyConfig proxy, int targetPort) {
    final explicit = proxy.forwardHost?.trim();
    if (explicit == null || explicit.isEmpty) {
      // 未指定目标主机时忽略只填了 forwardPort 的输入（M6）。
      return targetPort;
    }
    return proxy.forwardPort ?? targetPort;
  }
}
