import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import '../connection_error.dart';
import 'ssh_models.dart';

/// 交互式 shell（startShell / write / writeBytes / resize）的承担者。
///
/// 来自 stream 订阅的事件投递（onData / onError / onDone）通过注入的闭包
/// 送到 broker / state controller。session 与订阅本身的存放处是
/// [SshResourceManager]（attach / session 闭包）。
class SshInteractiveShell {
  SshInteractiveShell({
    required this.l10n,
    required this.isConnected,
    required this.client,
    required this.session,
    required this.attachSession,
    required this.setLastError,
    required this.onData,
    required this.onError,
    required this.onDone,
  });

  /// 本地化字符串 provider（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// 是否已连接（返回当前值的闭包）。
  final bool Function() isConnected;

  /// SSH transport 本体（返回当前值的闭包）。
  final SSHClient? Function() client;

  /// 当前的交互式 shell 会话（返回当前值的闭包）。
  final SSHSession? Function() session;

  /// session 与 stream 订阅的登记处（resource manager）。
  final void Function(
    SSHSession session,
    StreamSubscription<Uint8List> stdoutSubscription,
    StreamSubscription<Uint8List> stderrSubscription,
  )
  attachSession;

  /// lastError 的写入处（state controller）。
  final void Function(String?) setLastError;

  /// 数据接收的投递处（event broker）。
  final void Function(Uint8List data) onData;

  /// 错误的投递处（event broker）。
  final void Function(Object error) onError;

  /// shell 完成的投递处（facade 接线 state controller + event broker）。
  final void Function() onDone;

  // inventory: SSH-037
  // inventory: LEGACY-0154
  /// 启动交互式 shell
  ///
  /// [options] shell 选项
  Future<void> startShell([ShellOptions options = const ShellOptions()]) async {
    if (!isConnected() || client() == null) {
      throw SshConnectionError(l10n()?.sshNotConnected ?? 'Not connected');
    }

    try {
      final shellSession = await client()!.shell(
        pty: SSHPtyConfig(
          type: options.term,
          width: options.cols,
          height: options.rows,
        ),
      );

      // 设置 stdout/stderr 的监听器
      final stdoutSubscription = shellSession.stdout.listen(
        // inventory: SSH-LIFE-013
        _handleData,
        // inventory: SSH-LIFE-014
        onError: _handleError,
        // inventory: SSH-LIFE-015
        onDone: _handleDone,
      );

      final stderrSubscription = shellSession.stderr.listen(
        _handleData,
        onError: _handleError,
      );

      attachSession(shellSession, stdoutSubscription, stderrSubscription);
    } catch (e) {
      throw SshConnectionError(
        l10n()?.sshStartShellFailed(e.toString()) ??
            'Failed to start shell: $e',
        e,
      );
    }
  }

  /// 向 shell 写入数据
  ///
  /// [data] 要发送的数据（字符串）
  // inventory: SSH-038
  // inventory: LEGACY-0155
  void write(String data) {
    if (!isConnected() || session() == null) {
      throw SshConnectionError(
        l10n()?.sshNotConnectedOrShellNotStarted ??
            'Not connected or shell not started',
      );
    }
    session()!.write(utf8.encode(data));
  }

  // inventory: SSH-039
  // inventory: LEGACY-0156
  /// 向 shell 写入字节数据
  ///
  /// [data] 要发送的数据（字节）
  void writeBytes(Uint8List data) {
    if (!isConnected() || session() == null) {
      throw SshConnectionError(
        l10n()?.sshNotConnectedOrShellNotStarted ??
            'Not connected or shell not started',
      );
    }
    session()!.write(data);
  }

  // inventory: SSH-040
  // inventory: LEGACY-0157
  /// 修改终端尺寸
  ///
  /// [cols] 列数
  /// [rows] 行数
  void resize(int cols, int rows) {
    if (session() == null) {
      return; // 若 shell 尚未启动则不执行任何操作
    }

    try {
      session()!.resizeTerminal(cols, rows);
    } catch (e) {
      // 调整大小出错只做警告（非致命）
      setLastError('Failed to resize: $e');
    }
  }

  /// 数据接收处理函数
  void _handleData(Uint8List data) {
    onData(data);
  }

  /// 错误处理函数
  void _handleError(Object error) {
    setLastError(error.toString());
    onError(error);
  }

  /// 完成处理函数
  void _handleDone() {
    onDone();
  }
}
