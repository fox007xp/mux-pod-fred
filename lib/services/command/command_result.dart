/// 命令执行结果。
///
/// 各传输方式的输出分流状态不同，用 [CommandOutputSeparation] 显式标明
///（持久 shell 走 PTY，无法分离 stdout/stderr，因此是 merged）。
/// Codex 根因设计评审针对 bug2 的改进。
library;

/// 输出的分流状态。
enum CommandOutputSeparation {
  /// stdout 与 stderr 已分离（临时 SSH exec 通道）。
  separated,

  /// stdout 与 stderr 已合并（持久 PTY 通道）。
  merged,
}

/// 实际使用的传输通道。
enum CommandTransport { ephemeral, persistent }

/// 命令执行结果。
final class CommandResult {
  /// 标准输出（仅当 [outputSeparation] 为 [CommandOutputSeparation.separated] 时有效）。
  final String stdout;

  /// 标准错误（仅当 [outputSeparation] 为 [CommandOutputSeparation.separated] 时有效）。
  final String stderr;

  /// 合并输出（仅当 [outputSeparation] 为 [CommandOutputSeparation.merged] 时有效）。
  ///
  /// 从 PTY 读到的合并流。因无法还原 stdout/stderr 的事件先后顺序，
  /// 不称它为「combined output」，而明确命名为 merged。
  final String? mergedOutput;

  /// 退出码（无法获取时为 null）。
  final int? exitCode;

  /// 输出分流状态。
  final CommandOutputSeparation outputSeparation;

  /// 实际使用的传输通道。
  ///
  /// `persistentPreferred` 允许回退到临时通道，只有看结果的
  /// actual transport 才能观测到性能下降或 fallback 发生。
  final CommandTransport actualTransport;

  const CommandResult({
    this.stdout = '',
    this.stderr = '',
    this.mergedOutput,
    this.exitCode,
    required this.outputSeparation,
    required this.actualTransport,
  });

  /// 按输出分流状态返回主输出（merged 时取 [mergedOutput]，separated 时取 [stdout]）。
  ///
  /// 不命名为 `combinedOutput`，因为无法还原分离流之间的真实先后顺序。
  String get primaryOutput => outputSeparation == CommandOutputSeparation.merged
      ? (mergedOutput ?? '')
      : stdout;

  /// 从 separated 输出中取出 (stdout, stderr) 对。
  ///
  /// [outputSeparation] 为 merged 时 stderr 视为空串
  ///（调用方在合并输出上做错误分类）。
  @override
  String toString() =>
      'CommandResult(${outputSeparation.name}, ${actualTransport.name}, '
      'exitCode=$exitCode, ${primaryOutput.length} chars)';
}
