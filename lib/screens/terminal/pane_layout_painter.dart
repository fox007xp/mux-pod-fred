import 'package:flutter/material.dart';

import '../../services/backend/domain/multiplexer_pane.dart';

/// 绘制 pane 布局的 CustomPainter
///
/// 从通用 domain 类型（[MultiplexerPane]）的 pane 列表出发，使用 pane_left/pane_top
/// 精确还原实际布局（tmux / herdr 通用；保持类名不变：测试
/// helper `paneIndicatorPainter()` 靠 runtimeType 判别）。
class _PaneLayoutPainter extends CustomPainter {
  final List<MultiplexerPane> panes;
  final String? activePaneId;
  // inventory: LEGACY-0080
  final Color activeColor;
  final bool isDark;

  _PaneLayoutPainter({
    required this.panes,
    this.activePaneId,
    required this.activeColor,
    required this.isDark,
  });

  @override
  // inventory: LEGACY-0082
  void paint(Canvas canvas, Size size) {
    if (panes.isEmpty) return;

    // 把所有 pane 的 min 归一化到 0 起点（与 PaneLayoutVisualizer 相同的
    // 几何）。herdr 的 layout rect 不是 0 起点（实测 x:26 / y:1），
    // 减去 min 统一到 0 起点。tmux 按 0 起点解析，归一化是恒等变换。
    var minLeft = panes.first.left;
    var minTop = panes.first.top;
    int maxRight = 0;
    int maxBottom = 0;
    for (final pane in panes) {
      final right = pane.left + pane.width;
      final bottom = pane.top + pane.height;
      if (pane.left < minLeft) minLeft = pane.left;
      if (pane.top < minTop) minTop = pane.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }

    if (maxRight == 0 || maxBottom == 0) return;

    // 归一化到 0 起点后的整体尺寸
    maxRight -= minLeft;
    maxBottom -= minTop;
    if (maxRight == 0 || maxBottom == 0) return;

    // 计算缩放系数
    final scaleX = size.width / maxRight;
    final scaleY = size.height / maxBottom;
    final gap = 1.0;

    // 逐个 pane 绘制
    for (final pane in panes) {
      final isActive = pane.id == activePaneId;

      // 由实际位置与尺寸计算 Rect（已归一化到 0 起点）
      final left = (pane.left - minLeft) * scaleX;
      final top = (pane.top - minTop) * scaleY;
      final width = pane.width * scaleX - gap;
      final height = pane.height * scaleY - gap;

      final rect = Rect.fromLTWH(left, top, width, height);

      // 背景
      final bgPaint = Paint()
        ..color = isActive
            ? activeColor.withValues(alpha: 0.3)
            : (isDark ? Colors.black45 : Colors.grey.shade300);
      canvas.drawRect(rect, bgPaint);

      // 枠線
      final borderPaint = Paint()
        ..color = isActive
            ? activeColor
            : (isDark ? Colors.white30 : Colors.grey.shade500)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isActive ? 1.5 : 1.0;
      canvas.drawRect(rect, borderPaint);
    }
  }

  @override
  // inventory: LEGACY-0083
  bool shouldRepaint(covariant _PaneLayoutPainter oldDelegate) {
    // 保留原有 4 项（panes/activePaneId/activeColor/isDark），同时
    // 把 panes 比较强化为「长度 + 各 pane 的 id/left/top/width/height 显式比较」
    // （B-2）。[MultiplexerPane.==] 只比较 id，因此同一 id 下
    // 仅 rect 变化的 resize 也能触发重绘。
    if (activePaneId != oldDelegate.activePaneId ||
        activeColor != oldDelegate.activeColor ||
        isDark != oldDelegate.isDark) {
      return true;
    }
    if (panes.length != oldDelegate.panes.length) return true;
    for (var i = 0; i < panes.length; i++) {
      final a = panes[i];
      final b = oldDelegate.panes[i];
      if (a.id != b.id ||
          a.left != b.left ||
          a.top != b.top ||
          a.width != b.width ||
          a.height != b.height) {
        return true;
      }
    }
    return false;
  }
}

/// pane 布局小地图外壳（基于 [MultiplexerPane]，tmux / herdr 通用）。
///
/// 所有 pane 的 layout rect 为 0（无 layout），或 pane 数不超过 1 时，
/// 不绘制空框（HIGH-2）。点击后跳转到选择器显示。
class PaneIndicatorShell extends StatelessWidget {
  final List<MultiplexerPane> panes;
  final String? activePaneId;
  final VoidCallback onTap;

  const PaneIndicatorShell({
    super.key,
    required this.panes,
    this.activePaneId,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (panes.length <= 1) return const SizedBox.shrink();

    // 所有 pane 的 rect 为 0（无 layout）时不绘制空框（HIGH-2）。
    // min 归一化后整体尺寸为 0 时同理（painter 提前 return 时
    // 外壳的背景框仍会留下，因此在外壳侧守卫）。
    var minLeft = panes.first.left;
    var minTop = panes.first.top;
    var maxRight = 0;
    var maxBottom = 0;
    for (final pane in panes) {
      final right = pane.left + pane.width;
      final bottom = pane.top + pane.height;
      if (pane.left < minLeft) minLeft = pane.left;
      if (pane.top < minTop) minTop = pane.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }
    if (maxRight - minLeft == 0 || maxBottom - minTop == 0) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    // 指示器整体尺寸
    const double indicatorSize = 48.0;

    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: 0.5,
        child: Container(
          width: indicatorSize,
          height: indicatorSize,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: isDark ? Colors.black26 : Colors.black12,
            borderRadius: BorderRadius.circular(4),
          ),
          child: CustomPaint(
            size: Size(indicatorSize - 4, indicatorSize - 4),
            painter: _PaneLayoutPainter(
              panes: panes,
              activePaneId: activePaneId,
              activeColor: colorScheme.primary,
              isDark: isDark,
            ),
          ),
        ),
      ),
    );
  }
}

/// 右分割图标：左侧是既有 pane，右侧是新 pane（带 + 号）
class SplitRightIconPainter extends CustomPainter {
  // inventory: LEGACY-0085
  final Color color;

  SplitRightIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final w = size.width;
    final h = size.height;
    final pad = w * 0.1;
    final mid = w * 0.5;

    // 外枠
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(pad, pad, w - pad * 2, h - pad * 2),
        // inventory: LEGACY-0086
        const Radius.circular(2),
      ),
      paint,
    );

    // 分割線（中央縦線）
    // inventory: LEGACY-0087
    canvas.drawLine(Offset(mid, pad), Offset(mid, h - pad), paint);

    // 右侧画 + 号
    final plusPaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final cx = mid + (w - pad - mid) / 2;
    final cy = h / 2;
    final plusSize = w * 0.12;
    canvas.drawLine(
      Offset(cx - plusSize, cy),
      Offset(cx + plusSize, cy),
      plusPaint,
    );
    canvas.drawLine(
      Offset(cx, cy - plusSize),
      Offset(cx, cy + plusSize),
      plusPaint,
    );
  }

  @override
  bool shouldRepaint(covariant SplitRightIconPainter oldDelegate) =>
      color != oldDelegate.color;
}

/// 下分割图标：上方是既有 pane，下方是新 pane（带 + 号）
class SplitDownIconPainter extends CustomPainter {
  final Color color;

  SplitDownIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final w = size.width;
    final h = size.height;
    final pad = w * 0.1;
    final mid = h * 0.5;

    // 外枠
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(pad, pad, w - pad * 2, h - pad * 2),
        const Radius.circular(2),
      ),
      paint,
    );

    // 分割線（中央横線）
    canvas.drawLine(Offset(pad, mid), Offset(w - pad, mid), paint);

    // 下方画 + 号
    final plusPaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final cx = w / 2;
    final cy = mid + (h - pad - mid) / 2;
    final plusSize = w * 0.12;
    canvas.drawLine(
      Offset(cx - plusSize, cy),
      Offset(cx + plusSize, cy),
      plusPaint,
    );
    canvas.drawLine(
      Offset(cx, cy - plusSize),
      Offset(cx, cy + plusSize),
      plusPaint,
    );
  }

  @override
  bool shouldRepaint(covariant SplitDownIconPainter oldDelegate) =>
      color != oldDelegate.color;
}
