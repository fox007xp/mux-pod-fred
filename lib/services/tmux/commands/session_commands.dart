// inventory: TMUX-SESSION-CMD-000
/// 生成 tmux 会话操作（不含列表查询）的命令字符串
library;

import 'arg_quoting.dart';

/// 生成 tmux 会话操作（不含列表查询）的命令字符串。
class TmuxSessionCommands {
  // inventory: TMUX-CMD-004
  /// 检查指定会话是否存在
  static String has(String sessionName) {
    return 'tmux has-session -t ${ShellCommandComposer.quote(sessionName)} 2>/dev/null && echo "1" || echo "0"';
  }

  // inventory: TMUX-CMD-005
  /// 创建新会话
  static String create({
    required String name,
    String? windowName,
    String? startDirectory,
    bool detached = true,
  }) {
    final parts = ['tmux', 'new-session'];
    if (detached) parts.add('-d');
    parts.addAll(['-s', ShellCommandComposer.quote(name)]);
    if (windowName != null) {
      parts.addAll(['-n', ShellCommandComposer.quote(windowName)]);
    }
    if (startDirectory != null) {
      parts.addAll(['-c', ShellCommandComposer.quote(startDirectory)]);
    }
    return parts.join(' ');
  }

  // inventory: TMUX-CMD-006
  /// 结束会话
  static String kill(String sessionName) {
    return 'tmux kill-session -t ${ShellCommandComposer.quote(sessionName)}';
  }

  // inventory: TMUX-CMD-007
  /// 重命名会话
  static String rename(String oldName, String newName) {
    return 'tmux rename-session -t ${ShellCommandComposer.quote(oldName)} ${ShellCommandComposer.quote(newName)}';
  }

  // inventory: TMUX-CMD-041
  /// 连接到会话（attach）
  static String attach(String sessionName) {
    return 'tmux attach-session -t ${ShellCommandComposer.quote(sessionName)}';
  }

  // inventory: TMUX-CMD-042
  /// 分离会话（detach）
  static String detach({String? sessionName}) {
    if (sessionName != null) {
      return 'tmux detach-client -s ${ShellCommandComposer.quote(sessionName)}';
    }
    return 'tmux detach-client';
  }

  // inventory: TMUX-CMD-043
  /// 检查 tmux 服务端是否正在运行
  static String serverInfo() {
    return 'tmux server-info 2>&1';
  }

  // inventory: TMUX-CMD-044
  /// 获取 tmux 版本号
  static String version() {
    return 'tmux -V';
  }

  // inventory: TMUX-CMD-045
  /// 启动 tmux 服务端
  static String startServer() {
    return 'tmux start-server';
  }

  // inventory: TMUX-CMD-046
  /// 关闭 tmux 服务端
  static String killServer() {
    return 'tmux kill-server';
  }
}
