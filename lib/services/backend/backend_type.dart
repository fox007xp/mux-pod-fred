/// 多路复用器的 backend 类型。
enum BackendType {
  /// tmux backend
  tmux,

  /// herdr backend
  herdr;

  /// 返回字符串表示（用于 JSON）。
  String toJson() => name;

  /// 从 JSON 字符串还原 [BackendType]。
  ///
  /// 传入未知值时抛出 [FormatException]。
  static BackendType fromJson(String value) => parse(value);

  /// 从字符串表示解析 [BackendType]。
  ///
  /// 传入未知值时抛出 [FormatException]。
  static BackendType parse(String value) {
    for (final type in values) {
      if (type.name == value) return type;
    }
    throw FormatException('Unknown backend: $value');
  }
}
