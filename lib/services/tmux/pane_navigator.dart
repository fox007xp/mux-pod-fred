import 'dart:ui' show Offset;

import 'tmux_models.dart';

/// 滑动方向
// inventory: TMUX-NAV-005
enum SwipeDirection { up, down, left, right }

/// SwipeDirection 的方向反转
extension SwipeDirectionExtension on SwipeDirection {
  /// 返回相反方向（up↔down，left↔right）
  SwipeDirection get inverted => switch (this) {
    SwipeDirection.up => SwipeDirection.down,
    SwipeDirection.down => SwipeDirection.up,
    SwipeDirection.left => SwipeDirection.right,
    SwipeDirection.right => SwipeDirection.left,
  };
}

/// 窗格间的空间位置导航
///
/// 利用 TmuxPane 的 left/top/width/height 字段（字符单位）
/// 定位相邻窗格。
///
/// 由于 tmux 相邻窗格之间有 1 列/1 行的分隔条，
/// 相邻窗格的坐标为 `current.left + current.width + 1`。
/// 相邻判断使用 `>=`，因此不依赖分隔条的具体宽度。
// inventory: TMUX-NAV-001
class PaneNavigator {
  /// 查找指定方向上的相邻窗格
  ///
  /// [panes] 当前窗口内的全部窗格
  /// [current] 当前激活的窗格
  /// [direction] 滑动方向
  /// 找不到时返回 null
  // inventory: TMUX-NAV-002
  static TmuxPane? findAdjacentPane({
    required List<TmuxPane> panes,
    required TmuxPane current,
    required SwipeDirection direction,
  }) {
    if (panes.length <= 1) return null;

    final candidates = <TmuxPane>[];

    for (final pane in panes) {
      if (pane.id == current.id) continue;

      switch (direction) {
        case SwipeDirection.right:
          // 向右：候选窗格左边缘 ≥ 当前窗格右边缘，且纵向区间有重叠
          if (pane.left >= current.left + current.width &&
              _hasVerticalOverlap(current, pane)) {
            candidates.add(pane);
          }
        case SwipeDirection.left:
          // 向左：候选窗格右边缘 ≤ 当前窗格左边缘，且纵向区间有重叠
          if (pane.left + pane.width <= current.left &&
              _hasVerticalOverlap(current, pane)) {
            candidates.add(pane);
          }
        case SwipeDirection.down:
          // 向下：候选窗格上边缘 ≥ 当前窗格下边缘，且横向区间有重叠
          if (pane.top >= current.top + current.height &&
              _hasHorizontalOverlap(current, pane)) {
            candidates.add(pane);
          }
        case SwipeDirection.up:
          // 向上：候选窗格下边缘 ≤ 当前窗格上边缘，且横向区间有重叠
          if (pane.top + pane.height <= current.top &&
              _hasHorizontalOverlap(current, pane)) {
            candidates.add(pane);
          }
      }
    }

    if (candidates.isEmpty) return null;

    // 返回距离最近的候选窗格（按重心间曼哈顿距离衡量）
    candidates.sort((a, b) {
      final distA = _manhattanDistance(current, a);
      final distB = _manhattanDistance(current, b);
      return distA.compareTo(distB);
    });

    return candidates.first;
  }

  /// 返回四个方向上是否存在相邻窗格的映射表
  // inventory: TMUX-NAV-003
  static Map<SwipeDirection, bool> getNavigableDirections({
    required List<TmuxPane> panes,
    required TmuxPane current,
  }) {
    return {
      for (final dir in SwipeDirection.values)
        dir:
            findAdjacentPane(panes: panes, current: current, direction: dir) !=
            null,
    };
  }

  /// 根据双指滑动的位移 delta(dx, dy) 判断滑动方向
  ///
  /// 位移小于 [threshold] 阈值时返回 null
  // inventory: TMUX-NAV-004
  static SwipeDirection? detectSwipeDirection(
    Offset delta, {
    double threshold = 50.0,
  }) {
    final dx = delta.dx;
    final dy = delta.dy;
    if (dx.abs() > dy.abs()) {
      if (dx > threshold) return SwipeDirection.right;
      if (dx < -threshold) return SwipeDirection.left;
    } else {
      if (dy > threshold) return SwipeDirection.down;
      if (dy < -threshold) return SwipeDirection.up;
    }
    return null;
  }

  /// 判断纵向区间是否有重叠（横向移动时使用）
  static bool _hasVerticalOverlap(TmuxPane a, TmuxPane b) {
    return b.top < a.top + a.height && b.top + b.height > a.top;
  }

  /// 判断横向区间是否有重叠（纵向移动时使用）
  static bool _hasHorizontalOverlap(TmuxPane a, TmuxPane b) {
    return b.left < a.left + a.width && b.left + b.width > a.left;
  }

  /// 计算两矩形重心之间的曼哈顿距离
  static double _manhattanDistance(TmuxPane a, TmuxPane b) {
    final aCenterX = a.left + a.width / 2.0;
    final aCenterY = a.top + a.height / 2.0;
    final bCenterX = b.left + b.width / 2.0;
    final bCenterY = b.top + b.height / 2.0;
    return (aCenterX - bCenterX).abs() + (aCenterY - bCenterY).abs();
  }
}
