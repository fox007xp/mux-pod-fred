// inventory: TMUX-WINDOW-CMD-000
/// tmux 窗口操作（列表以外）的命令字符串生成
library;

import 'arg_quoting.dart';
import 'layout.dart';

/// tmux 窗口操作（列表以外）的命令字符串生成。
class TmuxWindowCommands {
  // inventory: TMUX-CMD-010
  /// 创建新窗口
  static String create({
    required String sessionName,
    String? windowName,
    String? startDirectory,
    bool background = false,
  }) {
    // 给会话名加上冒号，防止数字会话名（例如 "1"）
    // 被 tmux 误当成窗口索引。
    // （`tmux new-window -t 1` 指的是「当前会话的 1 号窗口」。
    //   写成 `-t 1:` 就能正确解析为会话「1」）
    final parts = [
      'tmux',
      'new-window',
      '-t',
      ShellCommandComposer.quote('$sessionName:'),
    ];
    if (background) parts.add('-d');
    if (windowName != null) {
      parts.addAll(['-n', ShellCommandComposer.quote(windowName)]);
    }
    if (startDirectory != null) {
      parts.addAll(['-c', ShellCommandComposer.quote(startDirectory)]);
    }
    return parts.join(' ');
  }

  // inventory: TMUX-CMD-011
  /// 选择窗口
  static String select(String sessionName, int windowIndex) {
    return 'tmux select-window -t ${ShellCommandComposer.quote(sessionName)}:$windowIndex';
  }

  // inventory: TMUX-CMD-012
  /// 删除窗口
  static String kill(String sessionName, int windowIndex) {
    return 'tmux kill-window -t ${ShellCommandComposer.quote(sessionName)}:$windowIndex';
  }

  // inventory: TMUX-CMD-013
  /// 修改窗口名
  static String rename(String sessionName, int windowIndex, String newName) {
    return 'tmux rename-window -t ${ShellCommandComposer.quote(sessionName)}:$windowIndex ${ShellCommandComposer.quote(newName)}';
  }

  // inventory: TMUX-CMD-023
  /// 把窗口调整到指定尺寸（需要 tmux 2.9+）
  static String resize(String target, {int? cols, int? rows}) {
    final args = <String>['-t', ShellCommandComposer.quote(target)];
    if (cols != null) args.addAll(['-x', '$cols']);
    if (rows != null) args.addAll(['-y', '$rows']);
    return 'tmux resize-window ${args.join(' ')}';
  }

  // inventory: TMUX-CMD-024
  /// 把窗口恢复为自动尺寸（跟随客户端）。
  /// 用 -A 立即调整到最大客户端尺寸，并解除 window-size 的 manual。
  static String resizeAuto(String target) {
    final t = ShellCommandComposer.quote(target);
    return 'tmux resize-window -t $t -A ; tmux set -uw -t $t window-size';
  }

  // inventory: TMUX-CMD-047
  /// 应用预定义布局
  static String selectLayout(String target, TmuxLayout layout) {
    return 'tmux select-layout -t ${ShellCommandComposer.quote(target)} ${layout.name}';
  }
}
