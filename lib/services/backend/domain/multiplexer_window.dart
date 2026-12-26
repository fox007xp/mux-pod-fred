import 'multiplexer_pane.dart';

/// 通用多路复用器的窗口模型（对应 tmux window / herdr tab）。
///
/// 仅保留展示所需字段的不可变类。
class MultiplexerWindow {
  /// 索引（tmux: window.index / herdr: tab.number）。
  final int index;

  /// 窗口 ID（tmux: "@0" / herdr: "w1:t1"）。
  final String? id;

  /// 显示名称（tmux: window.name / herdr: tab.label，为 null 时用 id）。
  final String name;

  /// 是否处于焦点中。
  final bool active;

  /// 下属窗格数量。
  final int paneCount;

  /// 下属窗格列表。
  final List<MultiplexerPane> panes;

  const MultiplexerWindow({
    required this.index,
    this.id,
    required this.name,
    this.active = false,
    this.paneCount = 0,
    this.panes = const [],
  });

  MultiplexerWindow copyWith({
    int? index,
    String? id,
    String? name,
    bool? active,
    int? paneCount,
    List<MultiplexerPane>? panes,
  }) {
    return MultiplexerWindow(
      index: index ?? this.index,
      id: id ?? this.id,
      name: name ?? this.name,
      active: active ?? this.active,
      paneCount: paneCount ?? this.paneCount,
      panes: panes ?? this.panes,
    );
  }

  @override
  String toString() =>
      'MultiplexerWindow($index: $name, panes: $paneCount, active: $active)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MultiplexerWindow &&
          runtimeType == other.runtimeType &&
          index == other.index &&
          id == other.id;

  @override
  int get hashCode => Object.hash(index, id);
}
