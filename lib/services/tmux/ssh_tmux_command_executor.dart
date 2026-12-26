// inventory: TMUX-SSH-EXEC-000
/// 封装 SSH 连接的 `TmuxCommandExecutor` 实现。
///
/// 涵盖 tmux 可执行文件检测、路径解析、输入专用 shell、restore trap 等，
/// 从 SSH 层剥离并承担 Tmux 特有职责。
///
/// 不依赖具体的 [SshClient]，而依赖 [BackendAdapter] 抽象，
/// 使用 [BackendInputTransport] / [TmuxInputTransport] 与输入 shell
/// 负责网络通信。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../command/command_request.dart';
import '../command/command_result.dart';
import 'tmux_backend.dart';
import 'tmux_command_executor.dart';
import 'tmux_executable_resolver.dart';
import 'tmux_shell_lifecycle.dart';

// inventory: TMUX-SSH-EXEC-001
class SshTmuxCommandExecutor implements TmuxCommandExecutor {
  final BackendAdapter _backend;
  final TmuxExecutableResolver _resolver;
  final String? _userExecutablePath;
  late final TmuxShellLifecycle _lifecycle;

  String? _lastRestoreTrapCommand;
  bool _detected = false;
  Future<void>? _detectFuture;

  // inventory: TMUX-SSH-EXEC-002
  SshTmuxCommandExecutor(this._backend, {String? userExecutablePath})
    : _userExecutablePath = userExecutablePath ?? _backend.userExecutablePath,
      _resolver = TmuxExecutableResolver() {
    _lifecycle = TmuxShellLifecycle(resolver: _resolver);
    _backend.onInputTransportRebooted = _reapplyLastRestoreTrap;
  }

  Future<void> _ensureDetected() async {
    if (_detected) return;
    if (_detectFuture != null) return _detectFuture!;
    _detectFuture = _resolver.detect(
      _BackendAdapterPathDetector(_backend),
      executablePath: _userExecutablePath,
    );
    try {
      await _detectFuture!;
      _detected = true;
    } catch (_) {
      _detected = false;
      _detectFuture = null;
      rethrow;
    }
  }

  @override
  // inventory: TMUX-SSH-EXEC-003
  bool get isConnected => _backend.isConnected;

  @override
  // inventory: TMUX-SSH-EXEC-005
  String? get tmuxPath => _resolver.tmuxPath;

  /// 内部使用的 [TmuxShellLifecycle]（供测试访问）。
  TmuxShellLifecycle get lifecycle => _lifecycle;

  @override
  // inventory: TMUX-SSH-EXEC-016
  /// [CommandExecutor] 实现。
  ///
  /// 检测到 tmux 可执行文件后，用 resolver 替换命令并交由 transport /
  /// 保持 timeout 与输出要求不变，直接委托给 [_backend]。
  Future<CommandResult> execute(CommandRequest request) async {
    await _ensureDetected();
    final resolved = _resolver.resolve(request.command);
    return _backend.execute(
      CommandRequest(
        command: resolved,
        transport: request.transport,
        output: request.output,
        timeout: request.timeout,
      ),
    );
  }

  @override
  // inventory: TMUX-SSH-EXEC-009
  void write(String data) {
    _backend.write(data);
  }

  @override
  // inventory: TMUX-SSH-EXEC-010
  Future<void> sendKeysCommand(String command) async {
    await _ensureDetected();
    final resolved = _resolver.resolve(command);
    final input = _backend.inputTransport;
    if (input != null && input.isStarted) {
      try {
        input.sendNoWait(resolved);
        return;
      } on TmuxTransportException {
        unawaited(_backend.restartInputTransport());
      }
    }
    await _backend.execute(
      CommandRequest(
        command: resolved,
        transport: CommandTransportPreference.ephemeralOnly,
        output: CommandOutputRequirement.outputOnly,
      ),
    );
  }

  @override
  // inventory: TMUX-SSH-EXEC-011
  Future<void> setWindowRestoreTrap(List<String> windowTargets) async {
    await _ensureDetected();
    final cmd = windowTargets.isEmpty
        ? _lifecycle.buildClearRestoreTrapCommand()
        : _lifecycle.buildRestoreTrapCommand(
            windowTargets,
            tmuxBin: _resolver.tmuxBin,
          );
    _lifecycle.setRestoreTrapCommand(windowTargets.isEmpty ? null : cmd);
    _lastRestoreTrapCommand = _lifecycle.currentRestoreTrapCommand;
    final input = _backend.inputTransport;
    if (input == null || !input.isStarted) return;
    try {
      input.sendNoWait(cmd);
    } on TmuxTransportException {
      unawaited(_backend.restartInputTransport());
    }
  }

  @override
  // inventory: TMUX-SSH-EXEC-012
  Future<void> restoreWindowsNoWait(List<String> targets) async {
    if (targets.isEmpty) return;
    await _ensureDetected();
    final input = _backend.inputTransport;
    for (final t in targets) {
      final cmd = _resolver.resolve(
        _lifecycle.buildResizeAutoCommand(t, tmuxBin: _resolver.tmuxBin),
      );
      if (input != null && input.isStarted) {
        try {
          input.sendNoWait(cmd);
          continue;
        } on TmuxTransportException {
          unawaited(_backend.restartInputTransport());
        }
      }
      try {
        await _backend.execute(
          CommandRequest(
            command: cmd,
            transport: CommandTransportPreference.ephemeralOnly,
            output: CommandOutputRequirement.outputOnly,
          ),
        );
      } on TmuxTransportException {
        unawaited(_backend.restartInputTransport());
      }
    }
  }

  // inventory: TMUX-SSH-EXEC-013
  /// 输入 shell 重启时重新应用上次设置的 restore trap。
  void _reapplyLastRestoreTrap() {
    final cmd = _lastRestoreTrapCommand;
    final input = _backend.inputTransport;
    if (cmd == null || input == null || !input.isStarted) return;
    try {
      input.sendNoWait(cmd);
    } on TmuxTransportException catch (e) {
      // 忽略重启刚完成时的发送失败
      debugPrint('[_reapplyLastRestoreTrap] send failed: $e');
    }
  }
}

// inventory: TMUX-SSH-EXEC-016
/// 将 [BackendAdapter] 当作 [TmuxPathDetector] 使用的轻量包装。
///
/// 若直接传入 [SshTmuxCommandExecutor] 自身会导致 `_ensureDetected` 递归，因此
/// 路径探测期间通过本包装只走原始底层传输通道。
class _BackendAdapterPathDetector implements TmuxPathDetector {
  final BackendAdapter _backend;

  _BackendAdapterPathDetector(this._backend);

  @override
  bool get isConnected => _backend.isConnected;

  @override
  Future<String> exec(String command, {Duration? timeout}) async {
    final result = await _backend.execute(
      CommandRequest(
        command: command,
        transport: CommandTransportPreference.ephemeralOnly,
        output: CommandOutputRequirement.outputOnly,
        timeout: timeout,
      ),
    );
    return result.primaryOutput;
  }

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    final result = await _backend.execute(
      CommandRequest(
        command: command,
        transport: CommandTransportPreference.ephemeralOnly,
        output: CommandOutputRequirement.separatedOutput,
        timeout: timeout,
      ),
    );
    return (
      stdout: result.stdout,
      stderr: result.stderr,
      exitCode: result.exitCode,
    );
  }
}

// inventory: TMUX-SSH-EXEC-014
/// 从 [BackendAdapter] 获取 [TmuxCommandExecutor] 的扩展。
///
/// 对同一个 backend 实例使用 [Expando]
/// 使 [SshTmuxCommandExecutor] 支持共享，从而让 tmux 路径检测等
/// 复用 restore trap 状态。
/// [BackendAdapter] 自身实现了 [TmuxCommandExecutor] 时
/// （如测试用的 [FakeSshClient]）不做二次包装直接返回。
final _sshExecutors = Expando<SshTmuxCommandExecutor>();

// inventory: TMUX-SSH-EXEC-015
extension BackendAdapterExecutor on BackendAdapter {
  TmuxCommandExecutor get tmuxExecutor {
    if (this is TmuxCommandExecutor) return this as TmuxCommandExecutor;
    return _sshExecutors[this] ??= SshTmuxCommandExecutor(
      this,
      userExecutablePath: userExecutablePath,
    );
  }
}
