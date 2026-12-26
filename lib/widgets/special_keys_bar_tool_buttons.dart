import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../l10n/l10n_ext.dart';
import '../theme/design_colors.dart';

/// 栏内固定尺寸的工具按钮组（36px 图标风格的导航/方向键/数字键、
/// 图片传输、'Cmd' 输入入口、铅笔、DirectInput 开关）。不持有状态。
///
/// 点击时的发送与修饰符消耗已内置在 onTap 回调里，
/// hapticFeedback 作为 props 传入（保持实时引用）。

/// 打开按钮管理画面的铅笔按钮（32×32，固定在第 1 行末尾、滚动区域之外）
class ManageButton extends StatelessWidget {
  const ManageButton({
    super.key,
    required this.onTap,
    required this.hapticFeedback,
  });

  final VoidCallback? onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: () {
        if (hapticFeedback) {
          HapticFeedback.selectionClick();
        }
        onTap?.call();
      },
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.grey.shade400,
          ),
        ),
        child: Center(
          child: Icon(
            Icons.edit_outlined,
            size: 18,
            color: isDark ? Colors.white70 : DesignColors.textSecondaryLight,
          ),
        ),
      ),
    );
  }
}

/// 导航键按钮（PgUp/PgDn 等，36px 图标风格）
class NavigationKeyButton extends StatelessWidget {
  const NavigationKeyButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.hapticFeedback,
  });

  final String label;
  final VoidCallback onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Center(
          child: Text(
            label,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 8,
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 方向键按钮（36px 图标风格）
class ArrowKeyButton extends StatelessWidget {
  const ArrowKeyButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.hapticFeedback,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Icon(icon, size: 16, color: colorScheme.onSurface),
      ),
    );
  }
}

/// 图片传输按钮（36px 图标风格）。
/// ※ 与既有的 `ImageTransferButton`（ConsumerWidget）是不同的东西，故另起名字。
class SpecialKeysImageButton extends StatelessWidget {
  const SpecialKeysImageButton({
    super.key,
    required this.onTap,
    required this.hapticFeedback,
  });

  final VoidCallback? onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Icon(
          Icons.image_outlined,
          size: 16,
          color: colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// 数字键按钮（DirectInput 启用时显示在方向键行）
class NumberKeyButton extends StatelessWidget {
  const NumberKeyButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.hapticFeedback,
  });

  final String label;
  final VoidCallback onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTapDown: (_) {
        if (hapticFeedback) {
          HapticFeedback.lightImpact();
        }
      },
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isDark
              ? DesignColors.keyBackground
              : DesignColors.keyBackgroundLight,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Center(
          child: Text(
            label,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 命令输入按钮（非 DirectInput 时通往输入框的入口，标签为 'Cmd'）。
class CmdInputButton extends StatelessWidget {
  const CmdInputButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final keyAccent = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          color: DesignColors.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: DesignColors.primary.withValues(alpha: 0.2),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.keyboard, size: 15, color: keyAccent),
                const SizedBox(width: 6),
                Text(
                  // "Cmd" keeps the non-direct toolbar compact enough for fixed nav keys.
                  'Cmd',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 12,
                    color: keyAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// DirectInput 模式的开关按钮
class DirectInputToggleButton extends StatelessWidget {
  const DirectInputToggleButton({
    super.key,
    required this.isEnabled,
    required this.onTap,
    required this.hapticFeedback,
  });

  final bool isEnabled;
  final VoidCallback? onTap;
  final bool hapticFeedback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fgColor = isEnabled
        ? (isDark ? DesignColors.success : DesignColors.successTextLight)
        : (isDark ? Colors.white70 : DesignColors.textSecondaryLight);
    return GestureDetector(
      onTap: () {
        if (hapticFeedback) {
          HapticFeedback.selectionClick();
        }
        onTap?.call();
      },
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: isEnabled
              ? (isDark
                    ? DesignColors.success.withValues(alpha: 0.3)
                    : DesignColors.keyActiveBackgroundLight)
              : (isDark
                    ? DesignColors.keyBackground
                    : DesignColors.keyBackgroundLight),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isEnabled
                ? DesignColors.success.withValues(alpha: 0.5)
                : (isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.grey.shade400),
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isEnabled ? Icons.flash_on : Icons.flash_off,
                size: 14,
                color: fgColor,
              ),
              const SizedBox(height: 1),
              // 图标下加一行文字，入口不再只有闪电图标。
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  context.l10n.keyBarDirectInput,
                  maxLines: 1,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 8,
                    fontWeight: FontWeight.w700,
                    color: fgColor,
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
