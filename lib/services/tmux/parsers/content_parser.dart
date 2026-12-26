// inventory: TMUX-CONTENT-PARSER-000
/// 解析 tmux 窗格内容与 ANSI 转义剥离
library;

import '../tmux_models.dart';

/// 解析 tmux 窗格内容与 ANSI 转义剥离。
class TmuxContentParser {
  // inventory: TMUX-PARSER-011
  /// 解析 capture-pane 输出（含 ANSI 转义序列）
  static TmuxPaneContent parse(
    String output, {
    int? width,
    int? height,
    bool stripTrailingEmptyLines = true,
  }) {
    final lines = output.split('\n');

    if (stripTrailingEmptyLines) {
      while (lines.isNotEmpty && lines.last.trim().isEmpty) {
        lines.removeLast();
      }
    }

    return TmuxPaneContent(
      lines: lines,
      width: width ?? _guessWidth(lines),
      height: lines.length,
      hasAnsiColors: output.contains('\x1b['),
    );
  }

  // inventory: TMUX-PARSER-012
  /// 从 capture-pane 输出提取纯文本
  static String stripAnsi(String text) {
    // 去除 ANSI 转义序列
    return text.replaceAll(RegExp(r'\x1b\[[0-9;]*[a-zA-Z]'), '');
  }

  // inventory: TMUX-PARSER-017
  /// 根据字符行推算终端宽度
  static int _guessWidth(List<String> lines) {
    if (lines.isEmpty) return 80;
    int maxWidth = 0;
    for (final line in lines) {
      final stripped = stripAnsi(line);
      if (stripped.length > maxWidth) {
        maxWidth = stripped.length;
      }
    }
    return maxWidth > 0 ? maxWidth : 80;
  }
}
