// inventory: TMUX-PANE-CMD-000
/// tmux 窗格结构操作的命令字符串生成
library;

import 'arg_quoting.dart';

/// tmux 窗格结构操作（列表查询除外）的命令字符串生成。
class TmuxPaneCommands {
  // inventory: TMUX-CMD-017
  /// 选中窗格
  static String select(String paneId) {
    return 'tmux select-pane -t ${ShellCommandComposer.quote(paneId)}';
  }

  // inventory: TMUX-CMD-018
  /// 拆分窗格（水平方向）
  static String splitHorizontal({
    required String target,
    String? startDirectory,
    int? percentage,
  }) {
    final parts = [
      'tmux',
      'split-window',
      '-h',
      '-t',
      ShellCommandComposer.quote(target),
    ];
    if (percentage != null) parts.addAll(['-p', percentage.toString()]);
    if (startDirectory != null) {
      parts.addAll(['-c', ShellCommandComposer.quote(startDirectory)]);
    }
    return parts.join(' ');
  }

  // inventory: TMUX-CMD-019
  /// 拆分窗格（垂直方向）
  static String splitVertical({
    required String target,
    String? startDirectory,
    int? percentage,
  }) {
    final parts = [
      'tmux',
      'split-window',
      '-v',
      '-t',
      ShellCommandComposer.quote(target),
    ];
    if (percentage != null) parts.addAll(['-p', percentage.toString()]);
    if (startDirectory != null) {
      parts.addAll(['-c', ShellCommandComposer.quote(startDirectory)]);
    }
    return parts.join(' ');
  }

  // inventory: TMUX-CMD-020
  /// 关闭窗格
  static String kill(String paneId) {
    return 'tmux kill-pane -t ${ShellCommandComposer.quote(paneId)}';
  }

  // inventory: TMUX-CMD-021
  /// 窗格缩放/取消缩放
  static String resize(String paneId, {bool zoom = true}) {
    return 'tmux resize-pane -t ${ShellCommandComposer.quote(paneId)} ${zoom ? '-Z' : '-z'}';
  }

  // inventory: TMUX-CMD-022
  /// 将窗格调整为指定尺寸
  /// cols/rows 可选（可只指定其中一项，未指定的一维 tmux 保持不变）
  static String resizeToSize(String paneId, {int? cols, int? rows}) {
    final args = <String>['-t', ShellCommandComposer.quote(paneId)];
    if (cols != null) args.addAll(['-x', '$cols']);
    if (rows != null) args.addAll(['-y', '$rows']);
    return 'tmux resize-pane ${args.join(' ')}';
  }
}
