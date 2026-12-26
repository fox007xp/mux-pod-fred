import 'multiplexer_window.dart';

/// 通用多路复用器的会话模型（对应 tmux session / herdr workspace）。
///
/// 只保存界面展示所需字段的不可变类。
class MultiplexerSession {
  /// 会话名称（tmux：session.name；herdr：workspace.label，为空则取 id）。
  final String name;

  /// 会话 ID（tmux: "$0" / herdr: "w1"）。
  final String? id;

  /// 下属窗口数量。
  final int windowCount;

  /// 是否有客户端附着（herdr 中对应 workspace 的焦点状态）。
  final bool attached;

  /// 下属窗口列表。
  final List<MultiplexerWindow> windows;

  const MultiplexerSession({
    required this.name,
    this.id,
    this.windowCount = 0,
    this.attached = false,
    this.windows = const [],
  });

  MultiplexerSession copyWith({
    String? name,
    String? id,
    int? windowCount,
    bool? attached,
    List<MultiplexerWindow>? windows,
  }) {
    return MultiplexerSession(
      name: name ?? this.name,
      id: id ?? this.id,
      windowCount: windowCount ?? this.windowCount,
      attached: attached ?? this.attached,
      windows: windows ?? this.windows,
    );
  }

  @override
  String toString() =>
      'MultiplexerSession($name, windows: $windowCount, attached: $attached)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MultiplexerSession &&
          runtimeType == other.runtimeType &&
          _identityKey == other._identityKey;

  @override
  int get hashCode => _identityKey.hashCode;

  /// 唯一性键：有 id 时为 `id__name`，否则为 `name`（兼容旧数据）。
  String get _identityKey =>
      id != null && id!.isNotEmpty ? '${id}__$name' : name;
}
