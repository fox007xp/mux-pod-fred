import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/design_colors.dart';

/// 滚动到页面底部的按钮
///
/// 放在 ESC/TAB 条上方，点击后滚动到最底部。
/// 激活时用实心背景显示，未激活时用半透明白框 + 白箭头 + 透明背景。
class ScrollToBottomButton extends StatefulWidget {
  final VoidCallback onPressed;

  /// 长按（锁定最底部）时的回调。为 null 则禁用长按。
  final VoidCallback? onLongPress;

  /// 锁定最底部期间始终显示并保持激活态。
  final bool locked;

  const ScrollToBottomButton({
    super.key,
    required this.onPressed,
    this.onLongPress,
    this.locked = false,
  });

  @override
  State<ScrollToBottomButton> createState() => ScrollToBottomButtonState();
}

class ScrollToBottomButtonState extends State<ScrollToBottomButton> {
  bool _active = false;
  bool _visible = false;
  Timer? _fadeTimer;

  /// 把按钮置为激活显示，3 秒后转为非激活。
  /// 锁定期间始终是激活显示，因此不预约淡出定时器。
  void show() {
    if (!mounted) return;
    _fadeTimer?.cancel();
    setState(() {
      _active = true;
      _visible = true;
    });
    if (widget.locked) return;
    _fadeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() {
        _active = false;
      });
    });
  }

  /// 完全隐藏按钮
  void hide() {
    if (!mounted) return;
    _fadeTimer?.cancel();
    setState(() {
      _active = false;
      _visible = false;
    });
  }

  @override
  void didUpdateWidget(ScrollToBottomButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 解锁后若仍在显示，则预约 3 秒淡出（防残留）。
    if (oldWidget.locked && !widget.locked && _visible) {
      _fadeTimer?.cancel();
      _fadeTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() {
          _active = false;
        });
      });
    }
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible || widget.locked;
    if (!visible) return const SizedBox.shrink();

    final active = _active || widget.locked;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final bgColor = active
        ? (isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight)
        : Colors.transparent;

    final borderColor = active
        ? colorScheme.outline.withValues(alpha: 0.3)
        : Colors.white.withValues(alpha: 0.15);

    final iconColor = active
        ? colorScheme.onSurface.withValues(alpha: 0.8)
        : Colors.white.withValues(alpha: 0.15);

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onPressed();
      },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [],
        ),
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: iconColor),
          duration: const Duration(milliseconds: 300),
          builder: (context, color, _) => Icon(
            widget.locked
                ? Icons.vertical_align_bottom
                : Icons.keyboard_double_arrow_down,
            size: 18,
            color: color,
          ),
        ),
      ),
    );
  }
}
