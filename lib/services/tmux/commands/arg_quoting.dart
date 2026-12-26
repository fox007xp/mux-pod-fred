// inventory: TMUX-ARG-QUOTING-000
/// shell 命令字符串的拼接（参数引用、连接、管道）
library;

/// shell 命令字符串拼接工具。
///
/// 负责 tmux 命令的参数引用、命令连接与管道连接。
class ShellCommandComposer {
  // inventory: TMUX-ESC-001
  /// 转义参数
  static String quote(String arg) {
    // 含控制字符（0x00-0x1F / 0x7F）时用 bash 的 ANSI-C quoting
    // （$'...'）发送。用双引号等常规引用符时，命令行
    // 内的控制字符（Ctrl+A = 移到行首、Ctrl+O = 历史操作等）会被交互 shell 的
    // readline 解释并丢失（与 herdr 的 _shellQuote 相同）。
    if (arg.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
      final buffer = StringBuffer("\$");
      buffer.write("'");
      for (final rune in arg.runes) {
        if (rune < 0x20 || rune == 0x7f) {
          buffer.write('\\x${rune.toRadixString(16).padLeft(2, '0')}');
        } else if (rune == 0x5c) {
          // backslash
          buffer.write(r'\\');
        } else if (rune == 0x27) {
          // single quote
          buffer.write(r"\'");
        } else {
          buffer.writeCharCode(rune);
        }
      }
      buffer.write("'");
      return buffer.toString();
    }

    // 转义 shell 特殊字符
    // 特殊字符：空格、引号、反斜杠、变量展开、反引号、
    // 通配符（*?）、波浪号（~）、注释（#）等
    if (arg.contains(
      RegExp(
        r'[\s"'
        "'"
        r'\\$`!{}\[\]<>|&;()*?~#]',
      ),
    )) {
      // 用双引号包裹，并转义内部的特殊字符
      final escaped = arg
          .replaceAll(r'\', r'\\')
          .replaceAll('"', r'\"')
          .replaceAll(r'$', r'\$')
          .replaceAll('`', r'\`');
      return '"$escaped"';
    }
    return arg;
  }

  // inventory: TMUX-UTIL-001
  /// 连接多条命令
  static String join(List<String> commands) {
    return commands.join(' && ');
  }

  // inventory: TMUX-UTIL-002
  /// 用管道连接命令
  static String pipeline(List<String> commands) {
    return commands.join(' | ');
  }
}
