/// 终端输入协议与操作模式的值类型定义（P3-2）。
///
/// `ansi_text_view.dart` 会 re-export 本文件，所以外部（terminal_screen
/// 和测试）的 import 路径不变。
library;

/// 按键输入事件
class KeyInputEvent {
  /// 按键数据（转义序列或字符）
  final String data;

  /// 是否为特殊键
  final bool isSpecialKey;

  /// tmux 格式的键名（Enter 时为 'Enter' 等）
  /// isSpecialKey 为 true 时使用
  final String? tmuxKeyName;

  const KeyInputEvent({
    required this.data,
    this.isSpecialKey = false,
    this.tmuxKeyName,
  });
}

/// 终端的操作模式
///
/// 3 种模式互斥（不能同时成立）：用 enum 值分离从结构上保证
/// 「Scroll 发送」与「选择」不会混在一起（D1）。
enum TerminalMode {
  /// 普通模式（按键输入有效、实时显示）
  normal,

  /// 选择模式（浏览历史 + 文本选择、tmux copy-mode / 应用实现的选字、保留缓冲）
  ///
  /// 由旧的 `TerminalMode.scroll` 重命名而来（D1）。
  select,

  /// 滚动发送模式（向应用发送 SGR 滚轮 / PgUp/PgDn / 字符键、
  /// 禁用本地滚动、不做文本选择、实时显示）
  scrollSend,
}
