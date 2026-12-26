import 'package:flutter/material.dart';
import 'app_theme_builder.dart';
import 'app_theme_palette.dart';
import 'app_text_theme.dart';

/// 应用主题定义（遵循 HTML 设计稿规范）的公开门面。
///
/// 组合已按职责拆分的部件（具体构建逻辑在构建器侧）：
/// - 颜色值与结构差异：[AppThemePalette]
/// - ThemeData 构建：[AppThemeBuilder]（单一构建器）
/// - 文本主题：[AppTextTheme]
class AppTheme {
  AppTheme._();

  /// 深色主题
  static ThemeData get dark =>
      AppThemeBuilder.build(AppThemePalette.dark, Brightness.dark);

  /// 浅色主题
  static ThemeData get light =>
      AppThemeBuilder.build(AppThemePalette.light, Brightness.light);

  /// JetBrains Mono 等宽字体
  static TextStyle get monoTextStyle => AppTextTheme.mono;
}
