// inventory: SSH-001
/// 经跳板机连接的传输错误（带 hop 坐标）。
library;

import '../connection_error.dart';

/// 表示经跳板机连接失败的异常。
///
/// 继承 [SshConnectionError]。**不继承 [SshAuthenticationError]**
/// （若派生自 SshAuthenticationError，会在 facade 既有的 catch 路径中
/// 被误覆盖为 connPrivateKeyUnreadable 一类消息——这是已实证的路径，
/// 此设计用于规避它，见 design-v2 §2(f)）。facade 会在既有 catch 之前接收该类型，
/// 把 wrap 前的（已本地化的）消息写入 lastError 后 rethrow。
class SshProxyConnectionError extends SshConnectionError {
  /// 失败的 hop 的 0 起始坐标（在 resolver 等 hop 处理之前失败时为 null）。
  final int? hopIndex;

  /// 失败的 hop 的主机（同上，可为 null）。
  final String? hopHost;

  /// 失败的 hop 的端口（同上，可为 null）。
  final int? hopPort;

  SshProxyConnectionError(
    super.message, [
    super.cause,
    this.hopIndex,
    this.hopHost,
    this.hopPort,
  ]);

  @override
  String toString() => 'SshProxyConnectionError: $message';
}
