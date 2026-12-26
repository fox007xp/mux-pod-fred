import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// 定义 Space Grotesk 的文本主题与 JetBrains Mono 的等宽样式。
class AppTextTheme {
  AppTextTheme._();

  /// 基于 Space Grotesk 的文本主题（暗/明通用）。
  static TextTheme get spaceGrotesk {
    return GoogleFonts.spaceGroteskTextTheme(
      const TextTheme(
        displayLarge: TextStyle(fontWeight: FontWeight.w700),
        displayMedium: TextStyle(fontWeight: FontWeight.w700),
        displaySmall: TextStyle(fontWeight: FontWeight.w700),
        headlineLarge: TextStyle(fontWeight: FontWeight.w700),
        headlineMedium: TextStyle(fontWeight: FontWeight.w700),
        headlineSmall: TextStyle(fontWeight: FontWeight.w600),
        titleLarge: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.5),
        titleMedium: TextStyle(fontWeight: FontWeight.w600),
        titleSmall: TextStyle(fontWeight: FontWeight.w500),
        bodyLarge: TextStyle(fontWeight: FontWeight.w400),
        bodyMedium: TextStyle(fontWeight: FontWeight.w400),
        bodySmall: TextStyle(fontWeight: FontWeight.w400),
        labelLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.5),
        labelMedium: TextStyle(fontWeight: FontWeight.w500),
        labelSmall: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.5),
      ),
    );
  }

  /// JetBrains Mono 等宽字体。
  static TextStyle get mono {
    return GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w400);
  }
}
