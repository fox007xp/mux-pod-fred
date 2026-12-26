import 'dart:math' as math;

import '../backend/domain/multiplexer_pane.dart';

/// 提供 herdr resize 与后端同公式计算的纯函数集合。
///
/// **基于 herdr CLI 0.7.5 实测契约（resize_conversion_notes.md）**。
/// 本类为 herdr 专用契约，不代表 tmux 等其它后端的规格
/// 不代表 tmux 的契约（E8：放在 lib/services/herdr/ 目录的原因）。
///
/// 实测契约要点（notes §A/C/D/E·C-2）：
/// - amount 是**加到**当前 ratio 上（目标 share 始终增大，不存在缩小方向。
///   负值按绝对值处理，加上不向 UI 输出负值的约定，本类
///   将 amount <= 0 视为无变化）。
/// - 单次 delta 上限为 0.5，结果 ratio 钳制在 [0.1, 0.9]。
/// - 换算成格数用 round(ratio × 容器宽度)。
/// - 越界操作（超出 [0.1,0.9]）返回 changed:false，实际为 noop。
///
/// 所有方法均为纯函数：**不抛异常、同步返回、无副作用**。
/// 尺寸未知或参数非法时不抛异常，用 null / false 表示。
class PaneResizeMath {
  PaneResizeMath._();

  /// 返回目标 pane 份额按比例 amount 增加后的结果。
  ///
  /// - 目标始终增大（无缩小方向·C-2）：`ratio + delta`
  /// - delta = `min(amount, 0.5)`（单次上限 0.5·notes §D）
  /// - 结果钳制在 [0.1, 0.9]（notes §C）
  /// - [amount] <= 0 按 delta 0（无变化）处理。herdr CLI 对负值
  ///   实测中存在按绝对值处理的情况，但 UI 约定只发送正值，
  ///   在此处从结构上排除负值异常（符号错误导致的反向扩大·R1）。
  static double applyDelta(double ratio, double amount) {
    final delta = amount > 0 ? math.min(amount, 0.5) : 0.0;
    return (ratio + delta).clamp(0.1, 0.9).toDouble();
  }

  /// 将 ratio 换算为容器尺寸的格数。
  ///
  /// 实测契约: `round(ratio × container)`（notes §A）。
  /// [container] <= 0 会导致除零，因此返回 null（守卫）。
  static int? cellsFor(double ratio, int container) {
    if (container <= 0) return null;
    return (ratio * container).round();
  }

  /// 根据归一化到 0 起点的 rect 粗略估算目标 pane 的份额比例。
  ///
  /// `MultiplexerPane` 不携带 ratio（F6），因此预览中需从 rect
  /// 使用估算出的比例（用户决策 8：界面标注「估算(estimated)」字样）。
  ///
  /// - 横向分割（左右排列）：pane 宽度小于容器宽度 → 宽度比例
  /// - 纵向分割（上下排列）：上述以外情况 → 高度比例
  /// - 尺寸未知（[pane] 或 [panes] 内 width/height <= 0、容器
  ///   尺寸 <= 0）返回 null（不除零·E1）
  static double? estimateRatio(
    MultiplexerPane pane,
    List<MultiplexerPane> panes,
  ) {
    if (panes.isEmpty) return null;
    if (pane.width <= 0 || pane.height <= 0) return null;

    // 归一化到 0 起点（减去所有 pane 的最小值，与 L6527-6547 方式相同）。
    var minLeft = panes.first.left;
    var minTop = panes.first.top;
    var maxRight = 0;
    var maxBottom = 0;
    for (final p in panes) {
      if (p.width <= 0 || p.height <= 0) return null;
      final right = p.left + p.width;
      final bottom = p.top + p.height;
      if (p.left < minLeft) minLeft = p.left;
      if (p.top < minTop) minTop = p.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }

    final containerWidth = maxRight - minLeft;
    final containerHeight = maxBottom - minTop;
    if (containerWidth <= 0 || containerHeight <= 0) return null;

    final paneWidth = pane.width.toDouble();
    if (paneWidth < containerWidth) {
      return (paneWidth / containerWidth).clamp(0.0, 1.0);
    }
    return (pane.height.toDouble() / containerHeight).clamp(0.0, 1.0);
  }

  /// 将绝对格数（Cols/Rows）的变化量换算成比例量（amount）。
  ///
  /// 将 [currentCells]（当前格数）到 [targetCells]（目标格数）的变化，
  /// 返回相对于容器格数 [containerCells] 的比例差值。
  ///
  /// - 換算式: `delta = targetCells/containerCells - currentCells/containerCells`
  /// - 应用单次调用的 delta 上限 0.5（notes §D）：
  ///   `clamp(-0.5, 0.5)`（**带符号**：正 = 增大，负 = 缩小）
  /// - [containerCells] <= 0 会导致除零，因此返回 null（守卫）
  /// - 不抛异常直接返回，同步且无副作用
  ///
  /// 将这个 delta 按 [PaneResizeMath.resolveDirection] 决定的方向
  /// 作为 `pane resize --amount <|delta|>` 发送（后端契约不变·Q-04）。
  static double? absoluteToDelta({
    required int currentCells,
    required int targetCells,
    required int containerCells,
  }) {
    if (containerCells <= 0) return null;
    final currentRatio = currentCells / containerCells;
    final targetRatio = targetCells / containerCells;
    final delta = targetRatio - currentRatio;
    return delta.clamp(-0.5, 0.5).toDouble();
  }

  /// 返回为了增减目标 pane 份额需要调整的相邻 pane 方向。
  ///
  /// 返回值含义（供调用方决定发送方向）：
  /// - [grow] = true：[target] 为**增大的方向**。若右（下）相邻存在
  ///   `'right'`（`'down'`），若左（上）相邻 pane 存在则 `'left'`（`'up'`）。
  ///   调用方发送 `writer.resizePane(target.id, 返回值, |delta|)`。
  /// - [grow] = false：[target] 为**被缩小的一方**。若右（下）相邻存在
  ///   `'right'`（`'down'`）= 增大该相邻 pane 并缩小 target。
  ///   调用方定位该相邻 pane，并确定从相邻侧看向 target 的
  ///   （返回方向的相反方向）发送 `|delta|`。
  /// - 两侧都有相邻 pane 时按 [grow] 选择优先方向（true → 右/下，
  ///   false → 左/上）。
  /// - 无相邻 pane 时返回 null（不发送，等同于 backend 返回 noop 的路径）。
  ///
  /// 相邻关系按矩形重叠判断（保持绝对坐标）：
  /// - 水平方向（[horizontal] = true）：垂直范围重叠，且右端在 target 右端之
  ///   左端在右邻左侧的 pane = 右邻 / 右端在 target 左端左侧的 pane = 左邻
  /// - 垂直方向（[horizontal] = false）：水平范围重叠，上下方向同理判断
  /// - 尺寸未知（width/height <= 0）的 pane 不参与判定（E1）
  ///
  /// 不抛异常直接返回，同步且无副作用。
  static String? resolveDirection({
    required MultiplexerPane target,
    required List<MultiplexerPane> panes,
    required bool horizontal,
    required bool grow,
  }) {
    if (target.width <= 0 || target.height <= 0) return null;

    final right = target.left + target.width;
    final bottom = target.top + target.height;

    var hasRight = false;
    var hasLeft = false;
    var hasDown = false;
    var hasUp = false;
    for (final p in panes) {
      if (p.id == target.id) continue;
      if (p.width <= 0 || p.height <= 0) continue;
      final overlapsVertically =
          p.top < bottom && p.top + p.height > target.top;
      final overlapsHorizontally =
          p.left < right && p.left + p.width > target.left;
      if (horizontal) {
        if (p.left >= right && overlapsVertically) {
          hasRight = true;
        } else if (p.left + p.width <= target.left && overlapsVertically) {
          hasLeft = true;
        }
      } else {
        if (p.top >= bottom && overlapsHorizontally) {
          hasDown = true;
        } else if (p.top + p.height <= target.top && overlapsHorizontally) {
          hasUp = true;
        }
      }
    }

    if (horizontal) {
      if (hasRight && (grow || !hasLeft)) return 'right';
      if (hasLeft) return 'left';
      return null;
    }
    if (hasDown && (grow || !hasUp)) return 'down';
    if (hasUp) return 'up';
    return null;
  }
}
