import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/design_colors.dart';

/// 表单输入框共用的外观装饰。
///
/// 将 8 处输入框重复出现的 [InputDecoration] 参数化提取。
/// 收敛到一处。参数到 InputDecoration 的映射与原实现
/// （connection_form_screen.dart 中各字段的写法）一一对应。
class ConnectionInputStyle {
  const ConnectionInputStyle._();

  /// 普通字段（name / host / port / username / path / deepLinkId）的
  /// 边框样式：圆角 12、filled、描边（含 enabled/focused 两种状态）。
  static InputDecoration decoration({
    required String hintText,
    required TextStyle hintStyle,
    required Color fillColor,
    required Color outlineColor,
    required Color primaryColor,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: hintStyle,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: fillColor,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: outlineColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: outlineColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: primaryColor),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }

  /// 无边框（无实线）字段（password / 密钥下拉框）。
  ///
  /// 当 [showFocusedBorder] 为 false 时不设置 [InputDecoration.focusedBorder]
  /// （密钥下拉框属于这种情况）。
  static InputDecoration borderlessDecoration({
    String? hintText,
    TextStyle? hintStyle,
    required Color fillColor,
    Color? primaryColor,
    Widget? prefixIcon,
    Widget? suffixIcon,
    bool showFocusedBorder = false,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: hintStyle,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: fillColor,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      focusedBorder: showFocusedBorder
          ? OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: primaryColor!),
            )
          : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }
}

/// 分组标题（大写、带字间距）。
class ConnectionSectionHeader extends StatelessWidget {
  const ConnectionSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: GoogleFonts.spaceGrotesk(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
          color: mutedColor,
        ),
      ),
    );
  }
}

/// 输入字段标签（大写、字号偏小）。
class ConnectionFieldLabel extends StatelessWidget {
  const ConnectionFieldLabel({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Text(
      label.toUpperCase(),
      style: GoogleFonts.spaceGrotesk(
        fontSize: 10,
        fontWeight: FontWeight.w500,
        letterSpacing: 1,
        color: isDark ? DesignColors.textMuted : DesignColors.textMutedLight,
      ),
    );
  }
}
