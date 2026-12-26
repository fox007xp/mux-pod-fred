// inventory: TMUX-LIST-CMD-000
/// 生成 tmux 列表获取命令（`-F` 输出）
library;

import '../tmux_delimiters.dart';
import 'arg_quoting.dart';

/// 生成 tmux 列表获取（`-F` 输出）命令与共用的格式串。
///
/// 使用与 TmuxParser 对应的格式字符串。
class TmuxListCommands {
  // inventory: TMUX-CMD-001
  /// Renders the `-F` argument of a list command from [fields].
  ///
  /// The delimiters are supplied per call ([TmuxDelimiters.random]) rather
  /// than fixed, so no session, window or pane name can contain one: see
  /// [TmuxDelimiters] for why they must also stay printable.
  static String _format(List<String> fields, TmuxDelimiters delimiters) =>
      '${fields.join(delimiters.field)}${delimiters.record}';

  // inventory: TMUX-CMD-002
  /// 获取 session 列表的命令（详细版）
  ///
  /// 输出格式：`session_name\tsession_created\tsession_attached\tsession_windows\tsession_id`
  static String sessions(TmuxDelimiters delimiters) {
    const fields = [
      '#{session_name}',
      '#{session_created}',
      '#{session_attached}',
      '#{session_windows}',
      '#{session_id}',
    ];
    return 'tmux list-sessions -F "${_format(fields, delimiters)}"';
  }

  // inventory: TMUX-CMD-003
  /// 获取 session 列表的命令（简易版）
  ///
  /// 输出格式：`session_name:session_windows:session_attached`
  static String sessionsSimple() {
    return 'tmux list-sessions -F "#{session_name}:#{session_windows}:#{session_attached}"';
  }

  // inventory: TMUX-CMD-008
  /// 获取 window 列表的命令（详细版）
  ///
  /// 输出格式：`window_index\twindow_id\twindow_name\twindow_active\twindow_panes\twindow_flags`
  static String windows(String sessionName, TmuxDelimiters delimiters) {
    const fields = [
      '#{window_index}',
      '#{window_id}',
      '#{window_name}',
      '#{window_active}',
      '#{window_panes}',
      '#{window_flags}',
    ];
    return 'tmux list-windows -t ${ShellCommandComposer.quote(sessionName)} -F "${_format(fields, delimiters)}"';
  }

  // inventory: TMUX-CMD-009
  /// 获取 window 列表的命令（简易版）
  ///
  /// 输出格式：`window_index:window_name:window_active:window_panes`
  static String windowsSimple(String sessionName) {
    return 'tmux list-windows -t ${ShellCommandComposer.quote(sessionName)} -F "'
        '#{window_index}:#{window_name}:#{window_active}:#{window_panes}"';
  }

  // inventory: TMUX-CMD-014
  /// 获取 pane 列表的命令（详细版）
  ///
  /// 输出格式：`pane_index\tpane_id\tpane_active\tpane_current_command\tpane_title\tpane_width\tpane_height\tcursor_x\tcursor_y`
  static String panes(
    String sessionName,
    int windowIndex,
    TmuxDelimiters delimiters,
  ) {
    const fields = [
      '#{pane_index}',
      '#{pane_id}',
      '#{pane_active}',
      '#{pane_current_command}',
      '#{pane_title}',
      '#{pane_width}',
      '#{pane_height}',
      '#{cursor_x}',
      '#{cursor_y}',
    ];
    return 'tmux list-panes -t ${ShellCommandComposer.quote(sessionName)}:$windowIndex '
        '-F "${_format(fields, delimiters)}"';
  }

  // inventory: TMUX-CMD-015
  /// 获取 pane 列表的命令（简易版）
  ///
  /// 输出格式：`pane_index:pane_id:pane_active:pane_width x pane_height`
  static String panesSimple(String sessionName, int windowIndex) {
    return 'tmux list-panes -t ${ShellCommandComposer.quote(sessionName)}:$windowIndex -F "'
        '#{pane_index}:#{pane_id}:#{pane_active}:#{pane_width}x#{pane_height}"';
  }

  // inventory: TMUX-CMD-016
  /// 获取全部 pane 的命令（用于构建 session 树）
  ///
  /// 输出格式：完整的树信息（含 window_flags）
  static String allPanes(TmuxDelimiters delimiters) {
    const fields = [
      '#{session_name}',
      '#{session_id}',
      '#{window_index}',
      '#{window_id}',
      '#{window_name}',
      '#{window_active}',
      '#{pane_index}',
      '#{pane_id}',
      '#{pane_active}',
      '#{pane_width}',
      '#{pane_height}',
      '#{pane_left}',
      '#{pane_top}',
      '#{pane_title}',
      '#{pane_current_command}',
      '#{cursor_x}',
      '#{cursor_y}',
      '#{pane_current_path}',
      '#{window_flags}',
    ];
    return 'tmux list-panes -a -F "${_format(fields, delimiters)}"';
  }
}
