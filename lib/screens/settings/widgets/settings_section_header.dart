import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../theme/design_colors.dart';

/// 设置页区块（分组）标题。
///
/// 不再使用 toUpperCase，并启用 Semantics(header: true)（F-2、D6）。
/// 转大写对日文等非拉丁文字无意义，语义上作为标题公开。
class SettingsSectionHeader extends StatelessWidget {
  final String title;

  const SettingsSectionHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: isDark
                ? DesignColors.textMuted
                : DesignColors.textMutedLight,
            letterSpacing: 1.5,
          ),
        ),
      ),
    );
  }
}
