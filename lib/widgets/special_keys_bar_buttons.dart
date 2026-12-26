import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/design_colors.dart';

/// 栏内仿按键的按钮组（32px、带标签、同时支持 Expanded 和固定宽度）。
/// 包含强调键（RET / S-RET）。不持有状态。
///
/// 点击时的发送和修饰键消耗已织入 onTap 回调，
/// hapticFeedback 作为 props 传入（保持实时引用）。
/// 固定尺寸、图标风格的工具按钮组在 special_keys_bar_tool_buttons.dart。

/// 特殊键按钮（按 tmux 格式发送）
class SpecialKeyButton extends StatelessWidget {
  const SpecialKeyButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.hapticFeedback,
    this.width,
  });

  final String label;
  final VoidCallback onTap;
  final bool hapticFeedback;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final button = GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border(
            bottom: BorderSide(
              color: isDark ? Colors.black : Colors.grey.shade400,
              width: 2,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.15),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface.withValues(alpha: 0.9),
              ),
            ),
          ),
        ),
      ),
    );
    return width == null
        ? Expanded(child: button)
        : SizedBox(width: width, child: button);
  }
}

/// 字面量键按钮（按原样作为字符发送）
class LiteralKeyButton extends StatelessWidget {
  const LiteralKeyButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.hapticFeedback,
    this.width,
  });

  final String label;
  final VoidCallback onTap;
  final bool hapticFeedback;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final button = GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border(
            bottom: BorderSide(
              color: isDark ? Colors.black : Colors.grey.shade400,
              width: 2,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.15),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface.withValues(alpha: 0.9),
              ),
            ),
          ),
        ),
      ),
    );
    return width == null
        ? Expanded(child: button)
        : SizedBox(width: width, child: button);
  }
}

/// 软修饰键按钮（用颜色表现按下状态）。按下状态通过
/// [isPressed] 传入，切换逻辑委托给 [onPressed]。
class ModifierButton extends StatelessWidget {
  const ModifierButton({
    super.key,
    required this.label,
    required this.isPressed,
    required this.onPressed,
    required this.hapticFeedback,
    this.width,
  });

  final String label;
  final bool isPressed;
  final VoidCallback onPressed;
  final bool hapticFeedback;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final button = GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onPressed,
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isPressed
              ? colorScheme.primary
              : (isDark
                    ? DesignColors.keyBackground
                    : DesignColors.keyBackgroundLight),
          borderRadius: BorderRadius.circular(4),
          border: Border(
            bottom: BorderSide(
              color: isPressed
                  ? colorScheme.primary
                  : (isDark ? Colors.black : Colors.grey.shade400),
              width: 2,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.15),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: isPressed ? colorScheme.onPrimary : colorScheme.primary,
              ),
            ),
          ),
        ),
      ),
    );
    return width == null
        ? Expanded(child: button)
        : SizedBox(width: width, child: button);
  }
}

/// Shift+Enter 键按钮（用于 Claude Code 的 AcceptEdits 等）
class ShiftEnterKeyButton extends StatelessWidget {
  const ShiftEnterKeyButton({
    super.key,
    required this.onTap,
    required this.hapticFeedback,
    this.width,
  });

  final VoidCallback onTap;
  final bool hapticFeedback;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final button = GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.secondary.withValues(alpha: 0.3)
              : DesignColors.keySretBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border(
            bottom: BorderSide(
              color: DesignColors.secondary.withValues(alpha: 0.5),
              width: 2,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'S-RET',
              maxLines: 1,
              softWrap: false,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 8,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? DesignColors.secondary
                    : DesignColors.secondaryTextLight,
              ),
            ),
          ),
        ),
      ),
    );
    return width == null
        ? Expanded(child: button)
        : SizedBox(width: width, child: button);
  }
}

/// ENTER 键按钮（单独发送 Enter）
class EnterKeyButton extends StatelessWidget {
  const EnterKeyButton({
    super.key,
    required this.onTap,
    required this.hapticFeedback,
    this.width,
  });

  final VoidCallback onTap;
  final bool hapticFeedback;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final keyAccent = Theme.of(context).colorScheme.primary;
    final button = GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        height: 32,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.primary.withValues(alpha: 0.3)
              : DesignColors.keyRetBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border(
            bottom: BorderSide(
              color: DesignColors.primary.withValues(alpha: 0.5),
              width: 2,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.keyboard_return, size: 12, color: keyAccent),
                const SizedBox(width: 2),
                Text(
                  'RET',
                  maxLines: 1,
                  softWrap: false,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: keyAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return width == null
        ? Expanded(child: button)
        : SizedBox(width: width, child: button);
  }
}
