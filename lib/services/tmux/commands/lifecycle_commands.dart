// inventory: TMUX-LIFECYCLE-CMD-000
/// 生成 tmux session 恢复 trap 的 shell 脚本
library;

import '../tmux_executable_resolver.dart';
import 'arg_quoting.dart';

/// 生成 tmux session 恢复 trap 的 shell 脚本。
class TmuxLifecycleCommands {
  // inventory: TMUX-CMD-025
  /// 组装 trap：在连接断开时由服务器侧自动恢复被 AutoResize 缩小的窗口。
  ///
  /// 即使应用因滑动结束、被强杀或崩溃而没能发出恢复命令就退出，
  /// SSH 通道关闭、输入 shell 收到 HUP/EXIT/TERM 时 tmux 窗口也会
  /// 恢复为自动大小（tmux server 与 SSH shell 是不同进程，仍存活，恢复命令能送达）。
  ///
  /// [tmuxBin] 是已探测到的 tmux 绝对路径（shell 退出时 PATH 可能被
  /// 精简，所以用绝对路径）。[targets] 为空时返回 [clearWindowRestoreTrap]。
  static String windowRestoreTrap(
    List<String> targets, {
    required String tmuxBin,
  }) {
    if (targets.isEmpty) return clearWindowRestoreTrap();
    // 把所有 target 合并到一次 tmux 启动里，用 \; 串联命令。避免 teardown 期间
    // 第二个 tmux 进程被 SIGKILL 打断，导致只执行了尺寸恢复
    // 而漏掉解除 window-size manual（单进程则两者一起完成）。
    final seq = targets
        .map((t) {
          final tt = ShellCommandComposer.quote(t);
          return 'resize-window -t $tt -A \\; set -uw -t $tt window-size';
        })
        .join(' \\; ');
    final quotedBin = TmuxExecutableResolver.shQuote(tmuxBin);
    final body = '$quotedBin $seq 2>/dev/null';
    // 必须 trap HUP：PTY 通道 close 时的 SIGHUP 若不显式 trap，shell 会
    // 直接退出而不执行 EXIT trap。body 是幂等的，HUP 之后 EXIT 再跑一遍也无害。
    // 用双引号包裹，以便安全嵌入 quotedBin 里的单引号。
    return 'trap "$body" EXIT HUP TERM';
  }

  // inventory: TMUX-CMD-026
  /// 解除 [windowRestoreTrap] 设置的 trap。
  static String clearWindowRestoreTrap() => 'trap - EXIT HUP TERM';
}
