import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import '../command/command_request.dart';
import '../command/command_result.dart';
import '../connection_error.dart';
import 'persistent_shell.dart';

/// 命令执行的执行者。**_execLock 的唯一持有者。**
///
/// 负责按 [CommandRequest] 的 transport / output 做 ephemeral / persistent
/// 路由、ephemeral 通道执行、exec 锁、以及从 [PersistentShellError]
/// 回退。shell 重启只通过 facade 接线的
/// [restartPollingShell] 闭包发起，不直接引用 shell manager。
/// 路由判定所需的资源与 l10n 也通过闭包注入解决。
class SshCommandExecutor {
  SshCommandExecutor({
    required this.l10n,
    required this.isConnected,
    required this.client,
    required this.pollingShell,
    required this.restartPollingShell,
  });

  /// 本地化字符串 provider（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// 是否已连接（返回当前值的闭包）。
  final bool Function() isConnected;

  /// SSH transport 本体（返回当前值的闭包）。
  final SSHClient? Function() client;

  /// 轮询用的持久 shell（返回当前值的闭包）。
  final PersistentShell? Function() pollingShell;

  /// 请求重启轮询 shell（经 facade 接线到 shell manager）。
  final Future<void> Function() restartPollingShell;

  /// exec 通道互斥控制用的锁
  Completer<void>? _execLock;

  /// 通用命令执行（[CommandExecutor] 实现）。
  ///
  /// 按 [CommandRequest.transport] / [CommandRequest.output]
  /// 路由到 ephemeral（每次开关通道）或 persistent（持久 shell）
  /// （Codex 根本设计评审、bug2 的根治方案）。
  ///
  /// - `persistentPreferred + separatedOutput` 一开始就路由到 ephemeral
  ///   （PTY 下无法分离）。
  /// - `persistentOnly` 在 shell 不可用时抛异常。
  /// - timeout 是整个 `execute()` 的 deadline。timeout 之后不会自动重跑。
  Future<CommandResult> execute(CommandRequest request) async {
    if (!isConnected() || client() == null) {
      throw SshConnectionError(l10n()?.sshNotConnected ?? 'Not connected');
    }
    if (!request.isValid) {
      throw ArgumentError(
        'Invalid CommandRequest: persistentOnly + separatedOutput is impossible '
        '(PTY cannot separate stdout/stderr): $request',
      );
    }

    final useEphemeral =
        request.output == CommandOutputRequirement.separatedOutput ||
        request.transport == CommandTransportPreference.ephemeralOnly;

    if (useEphemeral) {
      final result = await _executeEphemeral(request);
      return CommandResult(
        stdout: result.stdout,
        stderr: result.stderr,
        exitCode: result.exitCode,
        outputSeparation: CommandOutputSeparation.separated,
        actualTransport: CommandTransport.ephemeral,
      );
    }

    // persistent 路径（outputOnly / exitCode，PTY 下会合并输出）。
    if (pollingShell() == null || !pollingShell()!.isStarted) {
      if (request.transport == CommandTransportPreference.persistentOnly) {
        throw SshConnectionError(
          l10n()?.sshPersistentShellUnavailable ??
              'Persistent shell is not available',
        );
      }
      final result = await _executeEphemeral(request);
      return CommandResult(
        stdout: result.stdout,
        stderr: result.stderr,
        exitCode: result.exitCode,
        outputSeparation: CommandOutputSeparation.separated,
        actualTransport: CommandTransport.ephemeral,
      );
    }

    final captureExitCode = request.output == CommandOutputRequirement.exitCode;
    try {
      final result = captureExitCode
          ? await pollingShell()!.execWithExitCode(
              request.command,
              timeout: request.timeout,
            )
          : (
              output: await pollingShell()!.exec(
                request.command,
                timeout: request.timeout,
              ),
              exitCode: null,
            );
      return CommandResult(
        mergedOutput: result.output,
        exitCode: result.exitCode,
        outputSeparation: CommandOutputSeparation.merged,
        actualTransport: CommandTransport.persistent,
      );
    } on PersistentShellError catch (e) {
      // 只有 shell session 被断开时才重启并重试。
      // timeout（为防止混入 stale frame 而丢弃 shell）不会自动重跑
      // （执行结果未知，且要防止 mutation 被重复应用）。
      if (e.message.contains('closed') || e.message.contains('disposed')) {
        await restartPollingShell();
        final result = captureExitCode
            ? await pollingShell()!.execWithExitCode(
                request.command,
                timeout: request.timeout,
              )
            : (
                output: await pollingShell()!.exec(
                  request.command,
                  timeout: request.timeout,
                ),
                exitCode: null,
              );
        return CommandResult(
          mergedOutput: result.output,
          exitCode: result.exitCode,
          outputSeparation: CommandOutputSeparation.merged,
          actualTransport: CommandTransport.persistent,
        );
      }
      // 其他 persistent 错误（persistentOnly 无法回退）。
      if (request.transport == CommandTransportPreference.persistentOnly) {
        rethrow;
      }
      final result = await _executeEphemeral(request);
      return CommandResult(
        stdout: result.stdout,
        stderr: result.stderr,
        exitCode: result.exitCode,
        outputSeparation: CommandOutputSeparation.separated,
        actualTransport: CommandTransport.ephemeral,
      );
    }
  }

  /// ephemeral 且未指定 timeout 时的默认 deadline。
  static const Duration _defaultEphemeralTimeout = Duration(seconds: 10);

  /// 用 ephemeral（每次开关通道 + exec 锁串行化）执行命令。
  ///
  /// SSH exec 会把命令字符串用 `-c` 交给登录 shell（如 fish），
  /// 因此无法解析 bash 语法（`$'...'` 这类 ANSI-C quoting 等）。
  /// 为了与 [PersistentShell] 一样固定用 bash，exec 只启动 `bash -s`，
  /// 命令本体从 stdin 传入（不需要在登录 shell 里做引号处理）。
  Future<({String stdout, String stderr, int? exitCode})> _executeEphemeral(
    CommandRequest request,
  ) async {
    if (!isConnected() || client() == null) {
      throw SshConnectionError(l10n()?.sshNotConnected ?? 'Not connected');
    }

    try {
      // 用一个 deadline 约束从通道 open（client.execute）到等待输出的全过程。
      // 对端无声消失的连接上，open 响应可能永远不返回，于是握着 exec 锁
      // 的 execute() 一直不结束（probe / poll / verify 全部卡死）。
      // timeout 要挂在锁的内侧（挂外侧会变成一直持有锁）。
      return await _withExecLock(
        () => _runEphemeral(
          request,
        ).timeout(request.timeout ?? _defaultEphemeralTimeout),
      );
    } on TimeoutException {
      throw SshConnectionError(
        l10n()?.sshCommandTimedOut ?? 'Command execution timed out',
      );
    } catch (e) {
      throw SshConnectionError(
        l10n()?.sshExecuteCommandFailed(e.toString()) ??
            'Failed to execute command: $e',
        e,
      );
    }
  }

  /// 每次开关通道执行 [request]（在 exec 锁内侧调用）。
  Future<({String stdout, String stderr, int? exitCode})> _runEphemeral(
    CommandRequest request,
  ) async {
    final resolvedCommand = request.command;
    // ignore: avoid_init_to_null
    SSHSession? session = null;
    // ignore: avoid_init_to_null
    int? exitCode = null;
    final stdoutBytes = <int>[];
    final stderrBytes = <int>[];
    try {
      session = await client()!.execute('bash -s');
      session.write(utf8.encode('$resolvedCommand\n'));
      unawaited(session.stdin.close());

      final stdoutCompleter = Completer<void>();
      final stderrCompleter = Completer<void>();

      session.stdout.listen(
        (data) => stdoutBytes.addAll(data),
        onDone: () => stdoutCompleter.complete(),
        onError: (e) => stdoutCompleter.completeError(e),
      );

      session.stderr.listen(
        (data) => stderrBytes.addAll(data),
        onDone: () => stderrCompleter.complete(),
        onError: (e) => stderrCompleter.completeError(e),
      );

      if (request.timeout != null) {
        await Future.wait([
          stdoutCompleter.future,
          stderrCompleter.future,
        ]).timeout(request.timeout!);
      } else {
        await Future.wait([stdoutCompleter.future, stderrCompleter.future]);
      }

      exitCode = session.exitCode;
    } finally {
      session?.close();
    }

    return (
      stdout: utf8.decode(stdoutBytes, allowMalformed: true),
      stderr: utf8.decode(stderrBytes, allowMalformed: true),
      exitCode: exitCode,
    );
  }

  /// 独占使用 exec 通道
  Future<T> _withExecLock<T>(Future<T> Function() fn) async {
    while (_execLock != null) {
      await _execLock!.future;
    }
    final completer = Completer<void>();
    _execLock = completer;
    try {
      return await fn();
    } finally {
      _execLock = null;
      completer.complete();
    }
  }
}
