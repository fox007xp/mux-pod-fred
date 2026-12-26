import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

// inventory: SSH-043
/// managed PTY process（hidden herdr TUI 宿主用、[ SshClient.startManagedPty] 的产物）。
///
/// - stdout：显式 discard（订阅后丢弃。防止 SSH channel window 堵塞）
/// - stderr：用环形缓冲保留末尾 [maxStderrTail] 字节（诊断用）
/// - 结束检测：[done] 在「exit / channel close 任一发生时」触发
///   （监视 `session.done` + `stdout.done` + `stderr.done` 全部，验收条件 10）
/// - exitCode：从 [SSHSession.exitCode] getter 获取（不用 stream）
/// - [resize]：失败时 throw（为了判断是否收敛，不吞异常）
/// - [close]：发送 SIGTERM → 等待 done → channel close（幂等）
class ManagedPtyProcess {
  ManagedPtyProcess(this._session, {int maxStderrTail = 8192}) {
    // 开始监视 stdout/stderr 并检测完成（完成由 [done] 通知）。
    unawaited(_trackCompletion(maxStderrTail));
  }

  static const int _closeTimeoutMs = 500;

  final SSHSession _session;
  final List<int> _stderrTail = <int>[];
  final StreamController<void> _doneController =
      StreamController<void>.broadcast();
  bool _closed = false;

  /// 通知进程结束（exit / channel close / [close] 任一）。
  Stream<void> get done => _doneController.stream;

  /// 进程结束后的 exit code（未结束或未上报 exit 时为 null）。
  int? get exitCode => _session.exitCode;

  /// 因信号而非退出码结束时的信号名（没有则为 null）。
  String? get exitSignalName => _session.exitSignal?.signalName;

  /// stderr 的末尾（最多 8KB，诊断用）。
  String get stderrTail => utf8.decode(_stderrTail, allowMalformed: true);

  /// 修改 PTY 的窗口尺寸（SSH window-change → SIGWINCH）。
  ///
  /// 失败时 throw（为了判断是否成功，不吞异常）。结束后的调用也拒绝。
  void resize(int cols, int rows) {
    if (_closed) {
      throw StateError('Managed PTY is already closed');
    }
    _session.resizeTerminal(cols, rows);
  }

  /// 结束进程（SIGTERM → 等待 done → channel close，幂等）。
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      _session.kill(SSHSignal.TERM);
    } catch (_) {
      // 不支持信号的服务器改用 channel close。
    }
    try {
      await _session.done.timeout(
        const Duration(milliseconds: _closeTimeoutMs),
      );
    } catch (_) {
      // 超时也用 channel close 强制结束。
    }
    try {
      _session.close();
    } catch (_) {}
  }

  /// 设置 stdout / stderr 的监视并检测完成（验收条件 10、11）。
  ///
  /// - stdout：丢弃数据（discard）的同时监视 done
  /// - stderr：保留末尾 [maxStderrTail] 字节的同时监视 done
  /// - 等 3 个完成（session.done / stdout.done / stderr.done）后触发 [done]
  Future<void> _trackCompletion(int maxStderrTail) async {
    final stdoutDone = Completer<void>();
    final stderrDone = Completer<void>();
    // stdout：显式 discard（防止 channel window 堵塞）。
    _session.stdout.listen(
      (_) {},
      onDone: () {
        if (!stdoutDone.isCompleted) stdoutDone.complete();
      },
      onError: (Object _) {
        if (!stdoutDone.isCompleted) stdoutDone.complete();
      },
    );
    // stderr：保留末尾 + 监视 done。
    _session.stderr.listen(
      (data) {
        _stderrTail.addAll(data);
        if (_stderrTail.length > maxStderrTail) {
          _stderrTail.removeRange(0, _stderrTail.length - maxStderrTail);
        }
      },
      onDone: () {
        if (!stderrDone.isCompleted) stderrDone.complete();
      },
      onError: (Object _) {
        if (!stderrDone.isCompleted) stderrDone.complete();
      },
    );
    await Future.wait([
      _session.done.catchError((Object _) {}),
      stdoutDone.future,
      stderrDone.future,
    ]);
    if (!_doneController.isClosed) {
      _doneController.add(null);
    }
  }
}
