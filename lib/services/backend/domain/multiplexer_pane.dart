/// 通用多路复用器的窗格模型（对应 tmux pane / herdr pane）。
///
/// 只保存界面展示所需字段的不可变类。
/// 原有 tmux/herdr 模型保持不变，类型转换在各后端的
/// `*_to_domain.dart` 中完成。
class MultiplexerPane {
  /// 索引（tmux：pane.index；herdr：从 pane_id 提取数字，提取失败则取列表顺序）。
  final int index;

  /// 窗格 ID（tmux: "%0" / herdr: "w1:p1"）。
  final String id;

  /// 是否处于聚焦状态。
  final bool active;

  /// 进程当前工作目录。
  final String? currentPath;

  /// 显示区域左边缘（绝对坐标，未知则为 0）。
  final int left;

  /// 显示区域顶边缘（绝对坐标，未知则为 0）。
  final int top;

  /// 显示区域字符宽度（未知则为 0）。
  final int width;

  /// 显示区域字符高度（未知则为 0）。
  final int height;

  const MultiplexerPane({
    required this.index,
    required this.id,
    this.active = false,
    this.currentPath,
    this.left = 0,
    this.top = 0,
    this.width = 0,
    this.height = 0,
  });

  MultiplexerPane copyWith({
    int? index,
    String? id,
    bool? active,
    String? currentPath,
    int? left,
    int? top,
    int? width,
    int? height,
  }) {
    return MultiplexerPane(
      index: index ?? this.index,
      id: id ?? this.id,
      active: active ?? this.active,
      currentPath: currentPath ?? this.currentPath,
      left: left ?? this.left,
      top: top ?? this.top,
      width: width ?? this.width,
      height: height ?? this.height,
    );
  }

  @override
  String toString() =>
      'MultiplexerPane($index: $id, active: $active, currentPath: $currentPath, '
      'rect: ($left,$top ${width}x$height))';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MultiplexerPane &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}
