import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import 'ssh_models.dart';
import 'ssh_proxy_connection_error.dart';

/// 每个 hop 的套接字拨号（MR-6 注入点①，供测试）。
///
/// 仅用于到 hop 0 跳板机的 TCP 连接（hop 1 起经由前一 hop 的
/// 将 `forwardLocal` 返回值用作 socket）。
typedef SshProxySocketDialer =
    Future<SSHSocket> Function(String host, int port, {Duration? timeout});

/// 每个 hop 的 SSHClient 组装（MR-6 注入点②，供测试）。
///
/// 正式实现见 [buildHopClient]。测试通过控制 `authenticated` 完成时机
/// 控制 `forwardLocal` 的行为（返回 FakeSocket / 抛异常 / 不完成）
/// 返回可预置特定假数据的 fake 客户端。
typedef SshProxyHopClientFactory =
    Future<SSHClient> Function(
      SSHSocket socket,
      SshProxyHop hop, {
      required Duration? handshakeTimeout,
      required void Function() onAuthenticated,
      required Future<bool> Function(String type, Uint8List fingerprint)
      onVerifyHostKey,
    });

/// 各 hop 的主机密钥校验（由 connector 按 hop 坐标接线）。
typedef SshProxyHopVerifier =
    Future<bool> Function(SshProxyHop hop, String type, Uint8List fingerprint);

/// 正式环境的 hop SSHClient 组装（MR-6 未注入自定义工厂时使用）。
///
/// 密码认证用 [SshProxyHop.password]（已解析的明文），密钥认证用
/// 由 [SshProxyHop.privateKey]（已解析 PEM）组装，并传入 [handshakeTimeout]
/// 传给 dartssh2（L4：防止握手静默无响应）。主机密钥校验由
/// 委托给调用方注入了 hop 坐标的校验回调。
Future<SSHClient> buildHopClient(
  SSHSocket socket,
  SshProxyHop hop, {
  required Duration? handshakeTimeout,
  required void Function() onAuthenticated,
  required Future<bool> Function(String type, Uint8List fingerprint)
  onVerifyHostKey,
}) async {
  final privateKey = hop.privateKey;
  if (privateKey != null) {
    return SSHClient(
      socket,
      username: hop.username,
      identities: SSHKeyPair.fromPem(privateKey, hop.passphrase),
      onAuthenticated: onAuthenticated,
      onVerifyHostKey: onVerifyHostKey,
      handshakeTimeout: handshakeTimeout,
    );
  }
  return SSHClient(
    socket,
    username: hop.username,
    onPasswordRequest: () => hop.password ?? '',
    onAuthenticated: onAuthenticated,
    onVerifyHostKey: onVerifyHostKey,
    handshakeTimeout: handshakeTimeout,
  );
}

/// 跳板链路（隧道）建立过程的唯一负责类。
///
/// hop 拨号 → hop 握手（per-hop 超时 MR-1 +
/// [SSHClient.handshakeTimeout] L4）→ 用多层循环处理 `forwardLocal` 链
/// 构建完成。目标机的 SSHClient 组装和 `await authenticated` 放在
/// 由 SshConnector 现有路径负责（tunneler 只负责传入 socket）。
///
/// 职责分离（MR-2）：**失败路径的资源清理由 tunneler 自己负责**（自行清理 attach 前的窗口期
/// 泄漏缺口。facade 的 `disposeAll` 只关闭已 attach 的资源）。失败时
/// 将已建好的 hop 逆序关闭再重新抛出异常。**成功路径的资源注册
/// facade**（`attachConnection` + `attachJumpClients`）。
class SshProxyTunneler {
  SshProxyTunneler({
    required this.l10n,
    this.socketDialer = SSHSocket.connect,
    this.hopClientFactory = buildHopClient,
  });

  /// 本地化字符串提供者（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// MR-6 注入点①。
  final SshProxySocketDialer socketDialer;

  /// MR-6 注入点②。
  final SshProxyHopClientFactory hopClientFactory;

  /// 建立跳板链，并返回已转发到目标机的 socket 和
  /// 返回已构建好的各 hop 客户端列表（按跳转链顺序）。
  ///
  /// 向 [onVerifyHostKey] 传入带 hop 坐标的校验回调
  /// （由 connector 接入存储校验，主机密钥键名按 hop 坐标区分）。
  ///
  /// 失败时先把已建立的 hop 逆序 close 再
  /// [SshProxyConnectionError]（带 hop 坐标，消息已本地化）
  /// 抛出异常。
  Future<({SSHSocket socket, List<SSHClient> jumpClients})> tunnel({
    required SshProxyOptions proxy,
    required SshConnectOptions options,
    required SshProxyHopVerifier onVerifyHostKey,
  }) async {
    final hops = proxy.hops;
    final timeout = Duration(seconds: options.timeout);
    final built = <({SSHSocket socket, SSHClient client})>[];
    SshProxyHop? currentHop;
    int? currentHopIndex;
    try {
      SSHSocket? nextSocket;
      for (var i = 0; i < hops.length; i++) {
        final hop = hops[i];
        currentHopIndex = i;
        currentHop = hop;

        // 1. 获取 hop 套接字（hop 0 直接拨号，其余通过前一 hop 转发）
        final SSHSocket socket;
        if (i == 0) {
          try {
            socket = await socketDialer(hop.host, hop.port, timeout: timeout);
          } catch (e) {
            throw _error(
              l10n()?.connProxyDialFailed(hop.host, hop.port, e.toString()) ??
                  'Failed to connect to jump host '
                      '${hop.host}:${hop.port}: $e',
              e,
              i,
              hop,
            );
          }
        } else {
          socket = nextSocket!;
        }

        // 2. 组装 hop 握手用的客户端
        final SSHClient client;
        var hostKeyRejected = false;
        try {
          client = await hopClientFactory(
            socket,
            hop,
            handshakeTimeout: timeout,
            onAuthenticated: () {},
            onVerifyHostKey: (type, fingerprint) async {
              final ok = await onVerifyHostKey(hop, type, fingerprint);
              if (!ok) hostKeyRejected = true;
              return ok;
            },
          );
        } catch (e) {
          // socket 尚未登记（未加入 built 列表）因此在这里关闭
          socket.close();
          rethrow;
        }
        built.add((socket: socket, client: client));

        // 3. 等待 hop 认证完成（MR-1：per-hop 超时）
        try {
          await client.authenticated.timeout(timeout);
        } on TimeoutException catch (e) {
          throw _error(_timeoutMessage(hop), e, i, hop);
        } on SSHAuthAbortError catch (e) {
          if (hostKeyRejected) {
            // H1：将主机密钥拒绝转换为带 hop 坐标的错误
            throw _error(
              l10n()?.connProxyHostKeyRejected(hop.host, hop.port) ??
                  'Host key verification for jump host '
                      '${hop.host}:${hop.port} failed',
              e,
              i,
              hop,
            );
          }
          rethrow;
        } on SSHAuthFailError catch (e) {
          throw _error(
            l10n()?.connProxyAuthFailed(hop.host, hop.port) ??
                'Authentication to jump host ${hop.host}:${hop.port} failed',
            e,
            i,
            hop,
          );
        }

        // 4. 建立传输通道（MR-1：per-hop 超时）
        final forwardTarget = i + 1 < hops.length
            ? (host: hops[i + 1].host, port: hops[i + 1].port)
            : (host: proxy.forwardHost, port: proxy.forwardPort);
        try {
          nextSocket = await client
              .forwardLocal(forwardTarget.host, forwardTarget.port)
              .timeout(timeout);
        } on TimeoutException catch (e) {
          throw SshProxyConnectionError(
            _timeoutMessage(hop),
            e,
            i,
            hop.host,
            hop.port,
          );
        } catch (e) {
          // 例如 AllowTcpForwarding 被禁用的环境会归到此处
          throw SshProxyConnectionError(
            l10n()?.connProxyForwardFailed(
                  forwardTarget.host,
                  forwardTarget.port,
                ) ??
                'Could not reach ${forwardTarget.host}:'
                    '${forwardTarget.port} via the jump host',
            e,
            i,
            hop.host,
            hop.port,
          );
        }
      }
      return (
        socket: nextSocket!,
        jumpClients: built.map((entry) => entry.client).toList(),
      );
    } catch (e) {
      // MR-2：将已构建的 hop 从后往前 close 后再 rethrow。
      // hop client 的 close 在 dartssh2 中会触发 transport close → 所有通道
      // （包括中间的转发通道）也一并关闭。
      for (final entry in built.reversed) {
        entry.client.close();
        entry.socket.close();
      }
      if (e is SshProxyConnectionError) rethrow;
      if (currentHopIndex != null && currentHop != null) {
        throw _error(
          l10n()?.connProxyHopFailed(
                currentHop.host,
                currentHop.port,
                e.toString(),
              ) ??
              'Unexpected error while connecting through jump host '
                  '${currentHop.host}:${currentHop.port}: $e',
          e,
          currentHopIndex,
          currentHop,
        );
      }
      throw SshProxyConnectionError(e.toString(), e);
    }
  }

  /// 构造带 hop 坐标的错误。
  SshProxyConnectionError _error(
    String message,
    Object cause,
    int hopIndex,
    SshProxyHop hop,
  ) {
    return SshProxyConnectionError(
      message,
      cause,
      hopIndex,
      hop.host,
      hop.port,
    );
  }

  String _timeoutMessage(SshProxyHop hop) {
    return l10n()?.connProxyTimeout(hop.host, hop.port) ??
        'Timed out connecting to jump host ${hop.host}:${hop.port}';
  }
}
