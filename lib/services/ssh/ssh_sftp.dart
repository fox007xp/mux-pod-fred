import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/app_localizations.dart';
import '../connection_error.dart';

/// SFTP 客户端的缓存管理（openSftp）。
///
/// 首次调用时开启 SFTP 会话，之后返回缓存。
/// dartssh2 的 SftpClient.close() 不会释放 SSH 通道，
/// 所以在 SSH 连接的生命周期内复用同一个 SftpClient（资源由
/// [SshResourceManager] 持有，本类只做读写）。
class SshSftpAccess {
  SshSftpAccess({
    required this.l10n,
    required this.isConnected,
    required this.client,
    required this.cachedSftp,
    required this.setCachedSftp,
  });

  /// 本地化字符串 Provider（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// 是否已连接（返回当前值的闭包）。
  final bool Function() isConnected;

  /// SSH 传输本体（返回当前值的闭包）。
  final SSHClient? Function() client;

  /// 当前的 SFTP 缓存（返回当前值的闭包）。
  final SftpClient? Function() cachedSftp;

  /// SFTP 缓存的注册位置（resource manager）。
  final void Function(SftpClient?) setCachedSftp;

  // inventory: SSH-025
  // inventory: LEGACY-0149
  /// 获取 SFTP 客户端（带缓存）
  ///
  /// 调用方不得调用 close()。
  Future<SftpClient> openSftp() async {
    if (!isConnected() || client() == null) {
      throw SshConnectionError(
        l10n()?.sshSftpRequiresConnection ??
            'SFTP requires an active SSH connection',
      );
    }
    if (cachedSftp() != null) {
      debugPrint('[SshClient] openSftp: returning cached SftpClient');
      return cachedSftp()!;
    }
    debugPrint('[SshClient] openSftp: creating new SftpClient');
    final sftp = await client()!.sftp();
    setCachedSftp(sftp);
    return sftp;
  }
}
