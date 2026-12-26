// inventory: TMUX-LAYOUT-000
/// tmux 布局与分割方向的定义
library;

// inventory: TMUX-ENUM-001
/// pane 分割方向
enum SplitDirection {
  /// 向右分割（左右并排） - tmux split-window -h
  horizontal,

  /// 向下分割（上下并排） - tmux split-window -v
  vertical,
}

// inventory: TMUX-ENUM-002
/// tmux 布局
enum TmuxLayout {
  /// 等分水平分割
  evenHorizontal,

  /// 等分垂直分割
  evenVertical,

  /// 主 pane 放在上方
  mainHorizontal,

  /// 主 pane 放在左侧
  mainVertical,

  /// 平铺排列
  tiled,
}

extension TmuxLayoutExtension on TmuxLayout {
  // inventory: TMUX-EXT-001
  String get name {
    switch (this) {
      case TmuxLayout.evenHorizontal:
        return 'even-horizontal';
      case TmuxLayout.evenVertical:
        return 'even-vertical';
      case TmuxLayout.mainHorizontal:
        return 'main-horizontal';
      case TmuxLayout.mainVertical:
        return 'main-vertical';
      case TmuxLayout.tiled:
        return 'tiled';
    }
  }
}
