import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/app_localizations.dart';
import '../tmux/tmux_backend.dart';
import 'pending_shell_command.dart';
import 'persistent_shell_error.dart';
import 'shell_marker_protocol.dart';
import 'shell_marker_scanner.dart';
import 'shell_output_parser.dart';

export 'pending_shell_command.dart';
export 'persistent_shell_error.dart';

// inventory: SHELL-001
/// 持久 shell 会话
///
/// 写入命令，通过标记符检测输出结束并返回结果。
/// 消除开关通道开销，命令执行只需约 1 个 RTT。
///
/// 职责聚焦于「shell 会话生命周期管理（start/dispose/restart/sendNoWait）
/// 与命令执行协调（exec/execWithExitCode/timeout/poison 及 PENDING 管理）」。
/// 标记构造由 [ShellMarkerProtocol] 负责（每实例独立 nonce·SHELL-002），
/// 字节扫描交给 [ShellMarkerScanner]，输出语义解析交给 [ShellOutputParser]
/// 各自委托给底层客户端，在这里将它们组装为完整结果。
class PersistentShell implements TmuxInputTransport {
  final SSHClient _sshClient;
  SSHSession? _session;

  /// 本地化字符串（为 null 时回退为英文）。
  final AppLocalizations? _l10n;

  /// 构造标记符（nonce 按每个实例独立生成）。
  ///
  /// 禁止单例或 static 共享（共享会导致用户窗格内的程序
  /// 借此预测 END 标记并伪造捕获输出）。
  final ShellMarkerProtocol _markerProtocol = ShellMarkerProtocol();

  /// 以 O(n) 复杂度提取标记间输出的增量扫描器
  ///
  /// 不按 shell 实例共享，而是每次命令执行都新建
  /// 创建的扫描器（[PendingShellCommand.scanner]）。超时后旧命令迟到的
  /// 即便有迟到帧到达也不会影响新命令的扫描器（Bug 2 修复）
  /// 根本解决: stale frame 混入防止）。
  late final ShellMarkerScanner _sharedScanner = ShellMarkerScanner(
    startMarker: utf8.encode(_markerProtocol.startMarker),
    endMarker: utf8.encode(_markerProtocol.endMarker),
  );

  /// 正在执行的命令上下文（按单次命令隔离的状态）。
  ///
  /// 原先维护在 shell 实例级可变字段上（`_pendingCommand` / `_captureExitCode` /
  /// `_lastExitCode` / `_scanner`）维护改为按单次执行单元聚合管理
  /// （Codex 根本设计评审）。超时时通过 [close] 销毁 shell，因此
  /// 确保上一条命令的迟到输出帧不会混入新命令。
  PendingShellCommand? _pendingCommand;

  // inventory: SHELL-005
  /// shell 是否已启动
  @override
  // inventory: LEGACY-0051
  bool get isStarted => _session != null;

  /// 用于检测会话断开
  bool _isClosed = false;

  /// 当前是否有命令正在执行（用于重入检测）。
  bool get hasPendingCommand =>
      _pendingCommand != null && !_pendingCommand!.isCompleted;

  /// stdout 订阅
  StreamSubscription<Uint8List>? _stdoutSubscription;

  // inventory: SHELL-006
  PersistentShell(this._sshClient, {AppLocalizations? l10n}) : _l10n = l10n;

  // inventory: SHELL-008
  // inventory: LEGACY-0052
  /// 启动 shell 会话
  Future<void> start() async {
    if (_session != null) {
      return; // 已经启动过了
    }

    _session = await _sshClient.shell(
      pty: SSHPtyConfig(
        type: 'dumb', // 最小配置的 PTY（关闭终端转义序列处理）
        width: 200,
        height: 50,
      ),
    );

    _isClosed = false;

    // 开始监听 stdout
    _stdoutSubscription = _session!.stdout.listen(
      // inventory: SHELL-011
      _onData,
      // inventory: SHELL-012
      onDone: _onDone,
      // inventory: SHELL-013
      onError: _onError,
    );

    // 等待 shell 初始化（短暂等待直到提示符出现）
    await Future.delayed(const Duration(milliseconds: 100));

    // 即使 SSH 登录配置包含切换到 fish，后续的控制字符也不会
    // 为了能够使用 Bash 的 ANSI-C quoting 发送，将内部 shell 固定为 bash。
    // 丢弃 exec 前到达的初始输出（如 fish 的欢迎横幅）。
    _sharedScanner.reset();
    _session!.write(utf8.encode('exec bash --norc\n'));
    await Future.delayed(const Duration(milliseconds: 100));

    // 关闭 Bash 历史记录并抑制提示符。
    // - export HISTFILE=... ：在启动初始化文件后也不保存历史
    // - set +H ：关闭输入时字面 `!` 的历史展开
    _session!.write(
      utf8.encode(
        'export HISTFILE=/dev/null HISTSIZE=0 HISTFILESIZE=0 SAVEHIST=0 2>/dev/null;'
        ' set +H 2>/dev/null;'
        ' export PS1="" PS2="" 2>/dev/null; stty -echo -onlcr -opost\n',
      ),
    );
    await Future.delayed(const Duration(milliseconds: 100));

    // 清空缓冲区（丢弃 bash 启动与初始化命令的回显）
    _sharedScanner.reset();
  }

  // inventory: SHELL-009
  // inventory: LEGACY-0053
  /// 执行命令并获取结果
  ///
  /// [command] 要执行的命令
  /// [timeout] 超时时间（默认：5 秒）
  /// 返回值：命令的标准输出文本
  Future<String> exec(String command, {Duration? timeout}) async {
    final result = await _execFramed(
      command,
      timeout: timeout,
      captureExitCode: false,
    );
    return result.output;
  }

  /// 执行命令并同时获取退出码。
  ///
  /// 采用与 [exec] 相同的标记机制，在命令末尾附带退出码 RC 回显
  /// 进行包装捕获。herdr 在需要替代 [BackendAdapter.execWithExitCode] 时
  /// 根据退出码和 stderr 进行错误分类（target-not-found / server-down）
  /// 传输，因此即便走 persistent shell 也不能丢失退出码
  /// （Bug 2：修复渲染延迟，同时兼顾通道复用与错误分类）。
  ///
  /// 返回值：标记符之间的标准输出（已剔除 RC 回显）及退出码。
  /// stderr 在持久 shell（PTY）中会混入 stdout，因此不分离而是
  /// 由调用方（[SshClient.execPersistentWithExitCode]）负责错误分类。
  Future<({String output, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    return _execFramed(command, timeout: timeout, captureExitCode: true);
  }

  /// [exec] 与 [execWithExitCode] 的共用实现。
  ///
  /// [captureExitCode] 为 true 时，在命令后紧跟输出 RC 回显并
  /// 将退出码嵌入结束标记内，由 [ShellOutputParser] 从输出中提取。
  /// 为 false 时保持与原有 [exec] 相同的包装（不带 RC 回显）
  /// （不影响 tmux 现有 [exec] 调用方）。
  ///
  /// **timeout 时销毁并重启 shell**（防止过期帧混入）：
  /// 迟到的上一条命令起止标记帧不会被误当成下一条命令的结果
  /// 为避免被当作成功执行，超时后的命令不做自动重跑
  /// （因为不确定上次是否已执行成功，避免 mutation 重复生效）。
  Future<({String output, int? exitCode})> _execFramed(
    String command, {
    Duration? timeout,
    required bool captureExitCode,
  }) async {
    if (_session == null) {
      throw PersistentShellError(
        _l10n?.sshShellNotStarted ?? 'Shell not started',
      );
    }

    if (_isClosed) {
      throw PersistentShellError(
        _l10n?.sshShellSessionIsClosed ?? 'Shell session is closed',
      );
    }

    if (hasPendingCommand) {
      throw PersistentShellError(
        _l10n?.sshAnotherCommandRunning ?? 'Another command is already running',
      );
    }

    final pending = PendingShellCommand(
      captureExitCode: captureExitCode,
      scannerFactory: () => ShellMarkerScanner(
        startMarker: utf8.encode(_markerProtocol.startMarker),
        endMarker: utf8.encode(_markerProtocol.endMarker),
      ),
    );
    _pendingCommand = pending;

    // 构造带起止标记的命令字符串并发送（构造委托给
    // 由 ShellMarkerProtocol 负责。用 printf 输出标记（含 \x01 字节））
    _session!.write(
      utf8.encode(
        _markerProtocol.buildCommand(command, captureExitCode: captureExitCode),
      ),
    );

    // 带超时时间等待结果
    final effectiveTimeout = timeout ?? const Duration(seconds: 5);
    try {
      final output = await pending.completer.future.timeout(effectiveTimeout);
      _pendingCommand = null;
      return (output: output, exitCode: pending.exitCode);
    } on TimeoutException {
      // 超时后销毁并重启 shell（防止过期帧混入）。
      // shell 被销毁因此以错误结束当前 pending，下次 exec 在 shell 重启后再执行。
      await _poisonAfterTimeout();
      throw PersistentShellError(
        _l10n?.sshCommandTimedOut ?? 'Command execution timed out',
      );
    }
  }

  /// 超时发生时的 shell 销毁处理。
  ///
  /// 以错误完成 pending，取消 stdout 订阅并关闭 session，
  /// 恢复到可重启状态，避免旧 session 的迟到数据帧混入新 session
  /// 到达上层（已通过取消订阅 + 关闭 session 物理阻断）。
  /// 不对超时的命令自动重跑。
  Future<void> _poisonAfterTimeout() async {
    final pending = _pendingCommand;
    if (pending != null && !pending.isCompleted) {
      pending.completer.completeError(
        PersistentShellError(
          _l10n?.sshCommandTimedOut ?? 'Command execution timed out',
        ),
      );
    }
    _pendingCommand = null;
    _isClosed = true;

    await _stdoutSubscription?.cancel();
    _stdoutSubscription = null;

    _session?.close();
    _session = null;

    _sharedScanner.reset();
  }

  // inventory: SHELL-010
  /// 写入命令但不等待输出（fire-and-forget）。
  ///
  /// 专用于像 tmux send-keys 这样无输出、无需等待的命令。
  /// 效果通过后续轮询观察即可，无需等待返回，省去开关通道和
  /// 完全去掉 exec 锁与往返等待，在高延迟网络下也能立即发送。
  ///
  /// 因为不带标记符，禁止在此 shell 上混用 [exec]
  /// （混用会导致输入字节串扰）。只在独立专用通道上使用。
  @override
  // inventory: LEGACY-0054
  void sendNoWait(String command) {
    final session = _session;
    if (session == null) {
      throw TmuxTransportException(
        _l10n?.sshShellNotStarted ?? 'Shell not started',
      );
    }
    if (_isClosed) {
      throw TmuxTransportException(
        _l10n?.sshShellSessionIsClosed ?? 'Shell session is closed',
      );
    }
    try {
      session.write(utf8.encode('$command\n'));
    } catch (e) {
      throw TmuxTransportException(
        _l10n?.sshSendToShellFailed ?? 'Failed to send to shell',
        e,
      );
    }
  }

  /// 收到 stdout 时的处理
  void _onData(Uint8List data) {
    // 没有等待中的命令或命令已完成时忽略
    final pending = _pendingCommand;
    if (pending == null || pending.isCompleted) {
      return;
    }

    // 调试用途：检测 UTF-8 字符边界被截断（仅 debug 构建）
    // （属于解析器职责之外的诊断辅助逻辑，保留在主类中）
    assert(() {
      final chunkDecoded = utf8.decode(data, allowMalformed: true);
      if (chunkDecoded.contains('\uFFFD')) {
        final lastBytes = data.length > 6
            ? data.sublist(data.length - 6)
            : data;
        debugPrint(
          '[PersistentShell] UTF-8 boundary split detected!'
          ' chunk_size=${data.length}'
          ' last_bytes=${lastBytes.map((b) => '0x${b.toRadixString(16).padLeft(2, '0')}').join(' ')}',
        );
      }
      return true;
    }());

    // 在标记之间增量提取输出（O(n) 扫描）
    final between = pending.scanner.feed(data);
    if (between == null) {
      return;
    }

    // 对提取结果做语义解析（UTF-8 解码、CR 规范化、提取 RC 退出码、trim）
    final parsed = ShellOutputParser.parse(
      between,
      rcMarker: _markerProtocol.rcMarker,
      captureExitCode: pending.captureExitCode,
    );
    pending.exitCode = parsed.exitCode;

    // 先将 Completer 置为 null 再完成（防止重入）
    _pendingCommand = null;
    pending.completer.complete(parsed.output);
  }

  /// 会话结束时的清理处理
  void _onDone() {
    _isClosed = true;
    final pending = _pendingCommand;
    if (pending != null && !pending.isCompleted) {
      pending.completer.completeError(
        PersistentShellError(
          _l10n?.sshShellSessionClosed ?? 'Shell session closed',
        ),
      );
    }
    _pendingCommand = null;
  }

  /// 发生错误时的处理
  void _onError(Object error) {
    _isClosed = true;
    final pending = _pendingCommand;
    if (pending != null && !pending.isCompleted) {
      pending.completer.completeError(
        PersistentShellError('Shell error: $error'),
      );
    }
    _pendingCommand = null;
  }

  // inventory: SHELL-014
  // inventory: LEGACY-0055
  /// 重启 shell 会话
  ///
  /// 会话断开时调用
  Future<void> restart() async {
    // inventory: SHELL-015
    // inventory: LEGACY-0056
    await dispose();
    await start();
  }

  /// 释放资源
  Future<void> dispose() async {
    _isClosed = true;

    final pending = _pendingCommand;
    if (pending != null && !pending.isCompleted) {
      pending.completer.completeError(PersistentShellError('Shell disposed'));
    }
    _pendingCommand = null;

    await _stdoutSubscription?.cancel();
    _stdoutSubscription = null;

    _session?.close();
    _session = null;

    _sharedScanner.reset();
  }
}
