// inventory: TMUX-CONTENT-CMD-000
/// 生成获取 tmux 窗格内容的命令字符串
library;

import 'arg_quoting.dart';

/// 生成获取 tmux 窗格内容的命令字符串。
class TmuxContentCommands {
  // inventory: TMUX-CMD-037
  /// 捕获窗格内容（包含 ANSI 转义序列）
  static String capture(
    String paneId, {
    int? startLine,
    int? endLine,
    bool escapeSequences = true,
  }) {
    final parts = [
      'tmux',
      'capture-pane',
      '-t',
      ShellCommandComposer.quote(paneId),
      '-p',
    ];
    if (escapeSequences) parts.add('-e');
    if (startLine != null) parts.addAll(['-S', startLine.toString()]);
    if (endLine != null) parts.addAll(['-E', endLine.toString()]);
    return parts.join(' ');
  }

  // inventory: TMUX-CMD-038
  /// 捕获窗格当前可见区域内容
  static String captureVisible(String paneId) {
    return capture(paneId, escapeSequences: true);
  }

  // inventory: TMUX-CMD-039
  /// 捕获窗格的全部滚动历史内容
  static String captureAll(String paneId) {
    return capture(paneId, startLine: -32768, endLine: 32768);
  }

  // inventory: TMUX-CMD-033
  /// 获取光标位置与窗格尺寸
  static String cursorPosition(String target) {
    return 'tmux display-message -p -t ${ShellCommandComposer.quote(target)} "#{cursor_x},#{cursor_y},#{pane_width},#{pane_height}"';
  }

  // inventory: TMUX-CMD-034
  /// 获取窗格模式（用于检测 copy-mode）
  static String getMode(String target) {
    return 'tmux display-message -p -t ${ShellCommandComposer.quote(target)} "#{pane_mode}"';
  }

  // inventory: TMUX-CMD-040
  /// 设置指定会话的历史回溯保留行数。
  /// 不全局设置（-g）而仅作用于目标会话，避免影响用户的
  /// 不改写 tmux 服务器全局设置。按 tmux 机制，已有窗格不受新设置影响，
  /// 不追溯应用到已存在窗格，只对之后新建的窗格生效。
  static String setHistoryLimit(int lines, {required String target}) {
    return 'tmux set-option -t ${ShellCommandComposer.quote(target)} history-limit $lines';
  }
}
