/// 命令执行的通用抽象。
///
/// 不依赖 backend（SSH / tmux / herdr）的中立层。
/// 由 [BackendAdapter] 实现该 interface（Codex 根本设计评审、
/// bug2 根本修复）。把原有的 `exec` / `execPersistent` / `execWithExitCode` /
/// `execPersistentWithExitCode` 的笛卡尔积整合进 [CommandRequest]。
library;

import 'command_request.dart';
import 'command_result.dart';

/// 命令执行的抽象。
abstract interface class CommandExecutor {
  /// 按 [request] 执行命令。
  ///
  /// - transport / output 的要求在 [CommandRequest] 中明确。
  /// - 失败通过 [CommandResult] 的 exitCode 或异常（连接断开、超时等）体现。
  /// - timeout 是整个 `execute()` 的 deadline。超时后不会自动
  ///   重跑命令（因为执行结果未知）。
  Future<CommandResult> execute(CommandRequest request);
}
