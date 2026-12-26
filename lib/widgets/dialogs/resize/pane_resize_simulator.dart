import 'dart:math' as math;

import '../../../services/backend/domain/multiplexer_pane.dart';

/// 简易模拟 tmux 的 resize-pane（绝对 cols/rows，移植旧逻辑）。
///
/// 先确定尺寸，再全部重算位置。
/// 1. 计算窗口尺寸和分隔符
/// 2. 确定新尺寸（列宽、列内高度分配）
/// 3. 从上到下、从左到右重算位置
/// 4. 组装结果（列内 pane = copyWith / 左邻 = 只改宽度 / 其他 = 不变）
///
/// 已泛化为基于 [MultiplexerPane]（[TmuxPane] 由调用方
/// 做好 `toDomain()` 转换）。算法与原来相同，所以 tmux 侧
/// [ResizePaneDialog] 的预览结果与原来一致（保持兼容、H-6）。
///
/// 守卫/identity 条件（panes 为空 / 找不到目标 ID / winW 或 winH == 0 时
/// 原样返回输入列表）。是 resize 弹窗预览绘制专用的纯函数。
List<MultiplexerPane> simulatePaneResizeAbsolute({
  required List<MultiplexerPane> panes,
  required String targetId,
  required int newCols,
  required int newRows,
}) {
  if (panes.isEmpty) return panes;
  final target = panes.firstWhere(
    (p) => p.id == targetId,
    orElse: () => panes.first,
  );
  if (!panes.any((p) => p.id == targetId)) return panes;

  // === Step 1: 计算窗口尺寸与分隔符 ===
  int winW = 0, winH = 0;
  for (final p in panes) {
    winW = math.max(winW, p.left + p.width);
    winH = math.max(winH, p.top + p.height);
  }
  if (winW == 0 || winH == 0) return panes;

  // 同一列（与 target 的 left 相同）
  final colPanes = panes.where((p) => p.left == target.left).toList()
    ..sort((a, b) => a.top.compareTo(b.top));

  // 左邻 pane（紧邻该列左侧、且在垂直方向有重叠的 pane）
  final leftNeighbors = panes
      .where(
        (p) =>
            p.left != target.left &&
            p.left + p.width < target.left &&
            colPanes.any(
              (cm) => p.top < cm.top + cm.height && p.top + p.height > cm.top,
            ),
      )
      .toList();

  // 水平分隔符（列与左邻之间的空隙）
  int hSep = 1; // 默认值
  if (leftNeighbors.isNotEmpty) {
    hSep = target.left - (leftNeighbors.first.left + leftNeighbors.first.width);
    if (hSep < 0) hSep = 1;
  }

  // 垂直分隔符（列内 pane 之间的空隙）
  int vSep = 1; // 默认值
  if (colPanes.length >= 2) {
    vSep = colPanes[1].top - (colPanes[0].top + colPanes[0].height);
    if (vSep < 0) vSep = 1;
  }

  // === Step 2: 确定新尺寸 ===

  // 列宽（clamp：最小 1，最大 winW - hSep - 左邻最小 1）
  final maxColWidth = leftNeighbors.isNotEmpty ? winW - hSep - 1 : winW;
  final colWidth = newCols.clamp(1, maxColWidth);

  // 左邻宽度
  final leftWidth = leftNeighbors.isNotEmpty
      ? math.max<int>(1, winW - hSep - colWidth)
      : 0;

  // 列内高度分配
  // 列的总高度（原列占用的高度）
  final colTop = colPanes.first.top;
  final colBottom = colPanes.last.top + colPanes.last.height;
  final colTotalH = colBottom - colTop;
  final totalVSep = vSep * (colPanes.length - 1);
  final availableH = colTotalH - totalVSep;

  // target 的新高度（clamp：最小 1，最大 = 可用高度 - 其他 pane 各最小 1）
  final otherCount = colPanes.length - 1;
  final maxTargetH = availableH - otherCount; // 其它窗格至少各占 1
  final targetH = newRows.clamp(1, math.max<int>(1, maxTargetH));

  // 剩余高度按原比例分给其他 pane
  final int remainingH = math.max<int>(0, availableH - targetH);
  final otherOriginalSum = colPanes
      .where((p) => p.id != targetId)
      .fold<int>(0, (s, p) => s + p.height);

  final newHeights = <String, int>{};
  newHeights[targetId] = targetH;

  if (otherCount > 0 && otherOriginalSum > 0) {
    int distributed = 0;
    final others = colPanes.where((p) => p.id != targetId).toList();
    for (int i = 0; i < others.length; i++) {
      final p = others[i];
      if (i == others.length - 1) {
        // 最后一个 pane 吃掉全部剩余（调整零头）
        newHeights[p.id] = math.max<int>(1, remainingH - distributed);
      } else {
        final h = math.max(
          1,
          (remainingH * p.height / otherOriginalSum).round(),
        );
        newHeights[p.id] = h;
        distributed += h;
      }
    }
  }

  // === Step 3: 重算位置 ===

  // 左邻的新 left（保持原值）
  final newColLeft = leftNeighbors.isNotEmpty
      ? leftNeighbors.first.left + leftWidth + hSep
      : target.left; // 无左侧相邻窗格时保持原位

  // 没有左邻、但有右邻时
  // （该列在最左侧时位置仍为 0）

  // 从上到下重算列内的 top
  final newTops = <String, int>{};
  var currentTop = colTop;
  for (final p in colPanes) {
    newTops[p.id] = currentTop;
    currentTop += (newHeights[p.id] ?? p.height) + vSep;
  }

  // === Step 4: 组装结果 ===
  return panes.map((p) {
    if (colPanes.any((cp) => cp.id == p.id)) {
      // 列内 pane
      return p.copyWith(
        left: newColLeft,
        top: newTops[p.id] ?? p.top,
        width: colWidth,
        height: newHeights[p.id] ?? p.height,
      );
    } else if (leftNeighbors.any((ln) => ln.id == p.id)) {
      // 左邻 pane（改宽度，位置保持原值）
      return p.copyWith(width: leftWidth);
    } else {
      // 其他（不变）
      return p;
    }
  }).toList();
}
