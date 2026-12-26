import 'backend_type.dart';

/// 多路复用器（后端）的连接配置。
///
/// 持有使用哪个后端（[backend]）以及可选的可执行文件
/// 绝对路径（[executablePath]）。
class MultiplexerConfig {
  /// 所使用的后端。
  final BackendType backend;

  /// 用户指定的可执行文件路径（为 null 时自动探测）。
  final String? executablePath;

  /// copyWith 清除字段用的哨兵值。
  static const _kClearSentinel = Object();

  const MultiplexerConfig({required this.backend, this.executablePath});

  /// 针对 tmux 后端的便捷构造函数。
  const MultiplexerConfig.tmux([String? executablePath])
    : this(backend: BackendType.tmux, executablePath: executablePath);

  /// 返回部分字段更新后的副本。
  ///
  /// 向 [executablePath] 显式传 `null` 可清除 `executablePath`。
  MultiplexerConfig copyWith({
    BackendType? backend,
    Object? executablePath = _kClearSentinel,
  }) {
    return MultiplexerConfig(
      backend: backend ?? this.backend,
      executablePath: executablePath == _kClearSentinel
          ? this.executablePath
          : executablePath as String?,
    );
  }

  /// 序列化为 JSON。
  Map<String, dynamic> toJson() {
    return {'backend': backend.toJson(), 'executablePath': executablePath};
  }

  /// 从 JSON 恢复。
  ///
  /// 当给定的后端字符串未知时抛出 [FormatException]。
  factory MultiplexerConfig.fromJson(Map<String, dynamic> json) {
    final backendValue = json['backend'];
    if (backendValue is! String) {
      throw FormatException('backend must be a string: ${json['backend']}');
    }
    final backend = BackendType.fromJson(backendValue);
    return MultiplexerConfig(
      backend: backend,
      executablePath: json['executablePath'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MultiplexerConfig &&
          runtimeType == other.runtimeType &&
          backend == other.backend &&
          executablePath == other.executablePath;

  @override
  int get hashCode => Object.hash(backend, executablePath);

  @override
  String toString() =>
      'MultiplexerConfig(backend: ${backend.name}, executablePath: $executablePath)';
}
