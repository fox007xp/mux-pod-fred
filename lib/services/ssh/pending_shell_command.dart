import 'dart:async';

import 'shell_marker_scanner.dart';

/// 执行中命令的状态（per-command，不可变配置 + 可变进度）。
///
/// 把原先整个 shell 持有的 `_pendingCommand` / `_captureExitCode` /
/// `_lastExitCode` / `_scanner` 收敛到每个执行单元（Codex 根本设计评审、
/// bug2 的根本修复）。[scanner] 每个命令都重新创建，防止 timeout 之后
/// 旧命令的迟到帧混入新命令。
final class PendingShellCommand {
  PendingShellCommand({
    required this.captureExitCode,
    required ShellMarkerScanner Function() scannerFactory,
  }) : scanner = scannerFactory();

  /// 是否捕获退出码（是否附加了 RC 回显）。
  final bool captureExitCode;

  /// 等待该命令结果的 completer。
  final Completer<String> completer = Completer<String>();

  /// 该命令用的标记扫描器。
  final ShellMarkerScanner scanner;

  /// 捕获到的退出码（未捕获则为 null）。
  int? exitCode;

  bool get isCompleted => completer.isCompleted;
}
