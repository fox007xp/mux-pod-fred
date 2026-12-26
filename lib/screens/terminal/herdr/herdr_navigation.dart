import '../../../services/herdr/herdr_models.dart';
import '../../../services/tmux/pane_navigator.dart';

/// herdr：判断当前显示 pane 的各方向上是否存在相邻 pane（纯函数）。
///
/// 根据快照 layout（pane 的绝对坐标 rect），做与 [PaneNavigator] 类似的相邻判定。
/// 未获取到快照时返回 null（不显示滑动方向提示）。
Map<SwipeDirection, bool>? herdrNavigableDirections({
  required String? paneId,
  required HerdrSnapshot? snapshot,
}) {
  if (paneId == null || snapshot == null) return null;

  // 查找当前 pane 所属的 layout（标签页）
  HerdrLayout? layout;
  for (final l in snapshot.layouts) {
    if (l.panes.any((p) => p.paneId == paneId)) {
      layout = l;
      break;
    }
  }
  if (layout == null) return null;

  final current = layout.panes.where((p) => p.paneId == paneId).firstOrNull;
  if (current == null) return null;

  return {
    for (final dir in SwipeDirection.values)
      dir: herdrHasAdjacentPane(layout.panes, current, dir),
  };
}

/// 判断 herdr 布局内 [current] 在 [direction] 方向上是否存在相邻 pane。
bool herdrHasAdjacentPane(
  List<HerdrLayoutPane> panes,
  HerdrLayoutPane current,
  SwipeDirection direction,
) {
  if (panes.length <= 1) return false;
  for (final pane in panes) {
    if (pane.paneId == current.paneId) continue;
    final r = pane.rect;
    final c = current.rect;
    switch (direction) {
      case SwipeDirection.right:
        // 右：左边缘 ≥ 当前右边缘，且垂直方向有重叠
        if (r.x >= c.x + c.width && herdrVerticalOverlap(c, r)) {
          return true;
        }
      case SwipeDirection.left:
        // 左：右边缘 ≤ 当前左边缘，且垂直方向有重叠
        if (r.x + r.width <= c.x && herdrVerticalOverlap(c, r)) {
          return true;
        }
      case SwipeDirection.down:
        // 下：上边缘 ≥ 当前下边缘，且水平方向有重叠
        if (r.y >= c.y + c.height && herdrHorizontalOverlap(c, r)) {
          return true;
        }
      case SwipeDirection.up:
        // 上：下边缘 ≤ 当前上边缘，且水平方向有重叠
        if (r.y + r.height <= c.y && herdrHorizontalOverlap(c, r)) {
          return true;
        }
    }
  }
  return false;
}

bool herdrVerticalOverlap(HerdrRect a, HerdrRect b) =>
    a.y < b.y + b.height && b.y < a.y + a.height;

bool herdrHorizontalOverlap(HerdrRect a, HerdrRect b) =>
    a.x < b.x + b.width && b.x < a.x + a.width;

/// 方向取反（`'right'` ↔ `'left'`，`'down'` ↔ `'up'`）。
String herdrOppositeDirection(String direction) {
  return switch (direction) {
    'right' => 'left',
    'left' => 'right',
    'down' => 'up',
    'up' => 'down',
    _ => 'right',
  };
}
