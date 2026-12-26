// inventory: TMUX-EXEC-000
/// tmux 用 command executor 抽象
///
/// 由 SSH 等 transport 实现该 interface，使 TmuxFacade 不必了解 transport
/// 的细节就能执行 tmux 操作。
///
/// 扩展 [CommandExecutor]，命令执行基于 [CommandRequest]
/// （Codex 根本设计评审、bug2 根本修复）。
library;

import 'dart:async';

import '../command/command_executor.dart';

abstract interface class TmuxCommandExecutor implements CommandExecutor {
  bool get isConnected;
  String? get tmuxPath;

  Future<void> sendKeysCommand(String command);
  Future<void> setWindowRestoreTrap(List<String> windowTargets);
  Future<void> restoreWindowsNoWait(List<String> targets);
  void write(String data);
}
