import 'package:flutter/material.dart';

import '../../../services/tmux/pane_navigator.dart';
import '../../../theme/design_colors.dart';

/// 长按+滑动的视觉反馈浮层（P3-2，无状态）。
class AnsiSwipeOverlay extends StatelessWidget {
  const AnsiSwipeOverlay({
    super.key,
    required this.isLongPressing,
    required this.lastSwipeDirection,
  });

  /// 是否正在长按（切换透明度）。
  final bool isLongPressing;

  /// 最后确定的滑动方向（'Up'/'Down'/'Left'/'Right'）。null 表示未确定。
  final String? lastSwipeDirection;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AnimatedOpacity(
        opacity: isLongPressing ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 150),
        child: Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Stack(
            children: [
              // 上箭头
              Positioned(
                top: 8,
                left: 0,
                right: 0,
                child: Icon(
                  Icons.arrow_drop_up,
                  size: 40,
                  color: lastSwipeDirection == 'Up'
                      ? Colors.amber
                      : Colors.white.withValues(alpha: 0.6),
                ),
              ),
              // 下箭头
              Positioned(
                bottom: 8,
                left: 0,
                right: 0,
                child: Icon(
                  Icons.arrow_drop_down,
                  size: 40,
                  color: lastSwipeDirection == 'Down'
                      ? Colors.amber
                      : Colors.white.withValues(alpha: 0.6),
                ),
              ),
              // 左箭头
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Icon(
                  Icons.arrow_left,
                  size: 40,
                  color: lastSwipeDirection == 'Left'
                      ? Colors.amber
                      : Colors.white.withValues(alpha: 0.6),
                ),
              ),
              // 右箭头
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Icon(
                  Icons.arrow_right,
                  size: 40,
                  color: lastSwipeDirection == 'Right'
                      ? Colors.amber
                      : Colors.white.withValues(alpha: 0.6),
                ),
              ),
              // 中心的点
              Center(
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.4),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 到达边缘时的红色系闪烁（P3-2，无状态）。
class AnsiEdgeFlashOverlay extends StatelessWidget {
  const AnsiEdgeFlashOverlay({super.key, required this.direction});

  /// 到达边缘的方向。
  final SwipeDirection direction;

  @override
  Widget build(BuildContext context) {
    final alignment = switch (direction) {
      SwipeDirection.left => Alignment.centerLeft,
      SwipeDirection.right => Alignment.centerRight,
      SwipeDirection.up => Alignment.topCenter,
      SwipeDirection.down => Alignment.bottomCenter,
    };

    final isHorizontal =
        direction == SwipeDirection.left || direction == SwipeDirection.right;

    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: alignment,
          child: Container(
            width: isHorizontal ? 40 : double.infinity,
            height: isHorizontal ? double.infinity : 40,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: isHorizontal
                    ? (direction == SwipeDirection.left
                          ? Alignment.centerRight
                          : Alignment.centerLeft)
                    : (direction == SwipeDirection.up
                          ? Alignment.bottomCenter
                          : Alignment.topCenter),
                end: isHorizontal
                    ? (direction == SwipeDirection.left
                          ? Alignment.centerLeft
                          : Alignment.centerRight)
                    : (direction == SwipeDirection.up
                          ? Alignment.topCenter
                          : Alignment.bottomCenter),
                colors: [Colors.transparent, Colors.red.withValues(alpha: 0.4)],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 平移中的方向辉光（P3-2，无状态）。
class AnsiPanGlowOverlay extends StatelessWidget {
  const AnsiPanGlowOverlay({
    super.key,
    required this.panDelta,
    required this.navigableDirections,
  });

  /// 双指平移的累计移动量。
  final Offset panDelta;

  /// 各方向上是否存在 pane 的映射（为实时读取，每次 build 都更新）。
  final Map<SwipeDirection, bool>? navigableDirections;

  @override
  Widget build(BuildContext context) {
    final dx = panDelta.dx;
    final dy = panDelta.dy;

    // 移动量太小则不显示
    if (dx.abs() < 20.0 && dy.abs() < 20.0) {
      return const SizedBox.shrink();
    }

    SwipeDirection? direction;
    if (dx.abs() > dy.abs()) {
      direction = dx > 0 ? SwipeDirection.right : SwipeDirection.left;
    } else {
      direction = dy > 0 ? SwipeDirection.down : SwipeDirection.up;
    }

    final canNavigate = navigableDirections?[direction] ?? true;
    final color = canNavigate
        ? DesignColors.primary.withValues(alpha: 0.2)
        : Colors.red.withValues(alpha: 0.15);

    final alignment = switch (direction) {
      SwipeDirection.left => Alignment.centerLeft,
      SwipeDirection.right => Alignment.centerRight,
      SwipeDirection.up => Alignment.topCenter,
      SwipeDirection.down => Alignment.bottomCenter,
    };

    final isHorizontal =
        direction == SwipeDirection.left || direction == SwipeDirection.right;

    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: alignment,
          child: Container(
            width: isHorizontal ? 30 : double.infinity,
            height: isHorizontal ? double.infinity : 30,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: isHorizontal
                    ? (direction == SwipeDirection.left
                          ? Alignment.centerRight
                          : Alignment.centerLeft)
                    : (direction == SwipeDirection.up
                          ? Alignment.bottomCenter
                          : Alignment.topCenter),
                end: isHorizontal
                    ? (direction == SwipeDirection.left
                          ? Alignment.centerLeft
                          : Alignment.centerRight)
                    : (direction == SwipeDirection.up
                          ? Alignment.topCenter
                          : Alignment.bottomCenter),
                colors: [Colors.transparent, color],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 双指滑动的视觉反馈分发器（P3-2，无状态）。
///
/// 优先显示到达边缘的闪烁，其次是平移中的辉光，其余不显示（SizedBox.shrink）。
class AnsiTwoFingerOverlay extends StatelessWidget {
  const AnsiTwoFingerOverlay({
    super.key,
    required this.twoFingerSwipeResult,
    required this.isTwoFingerPanning,
    required this.panDelta,
    required this.navigableDirections,
  });

  /// 到达边缘时的闪烁方向（null 则不闪烁）。
  final SwipeDirection? twoFingerSwipeResult;

  /// 是否正在双指平移。
  final bool isTwoFingerPanning;

  /// 平移中的累计移动量。
  final Offset panDelta;

  /// 各方向上是否存在 pane 的映射。
  final Map<SwipeDirection, bool>? navigableDirections;

  @override
  Widget build(BuildContext context) {
    // 显示到达边缘时的闪烁
    if (twoFingerSwipeResult != null) {
      return AnsiEdgeFlashOverlay(direction: twoFingerSwipeResult!);
    }

    // 显示平移中的边缘辉光
    if (isTwoFingerPanning) {
      return AnsiPanGlowOverlay(
        panDelta: panDelta,
        navigableDirections: navigableDirections,
      );
    }

    return const SizedBox.shrink();
  }
}
