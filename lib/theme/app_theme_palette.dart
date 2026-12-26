import 'package:flutter/material.dart';
import 'design_colors.dart';

/// 保存 dark / light 色值组合与结构差异标志的不可变数据。
///
/// [AppThemeBuilder.build] 是唯一消费方。值全部为已解析的 [Color]，
/// 主题构建器内不放颜色运算（如 withValues 等）。
///
/// ## 对照表（提取自 HEAD 的 dark / light 构建器）
///
/// ColorScheme 的差异（10 个字段）：
/// - onPrimary / onSecondary: dark=Colors.black / light=Colors.white
/// - primaryContainer / secondaryContainer: dark=primary a0.2 / light=primary a0.1
/// - onPrimaryContainer / onSecondaryContainer: dark=primary / light=primaryLight
/// - surface: dark=surfaceDark / light=surfaceLight
/// - onSurface: dark=textPrimary / light=textPrimaryLight
/// - outline: dark=borderDark / light=borderLight
/// - outlineVariant：outline 的 a0.5 透明度
///
/// 子主题差异：
/// - scaffoldBackground: backgroundDark / backgroundLight
/// - appBarBackground: canvasDark a0.95 / canvasLight a0.95
/// - navBackground（bottomNav / navBar）: backgroundDark a0.9 / backgroundLight a0.9
/// - inputFill: inputDark / inputLight
/// - textMuted（input label / navBar 未选中 / segmented 未选中 fg / switch thumb 未选中）:
///   textMuted / textMutedLight
/// - hintColor: dark=textMuted a0.7 / light=textMutedLight（不透明，保对比度）
/// - textSecondary（iconTheme）: textSecondary / textSecondaryLight
///
/// ## 结构差异（不是颜色值，而是「值类型」不同的地方）
/// 1. [fabElevation]: dark=0 / light=2
/// 2. [segmentedUnselectedBackground]: dark=Colors.black a0.4 / light=inputLight
/// 3. [enabledBorder]: dark=Colors.white a0.1 / light=borderLight
/// 4. [hasSwitchTheme]：dark=false（无 switchTheme）/ light=true
///    （[switchTrackSelected] 为浅色专用轨道选中色：primary a0.3）
///
/// ※ 按钮前景色（[fabForeground]、[elevatedButtonForeground]、
///   [segmentedSelectedForeground]）在浅色下若为白字，在品牌亮青（#00C0D1）上
///   对比度为 2.22:1 未达到 WCAG AA，因此与 dark 统一使用 Colors.black。
///   ColorScheme.primary 在浅色下为深青 [DesignColors.primaryLight]，深色为
///   使用亮青 primary，文字和填充用途均满足 4.5:1 以上对比度。
class AppThemePalette {
  const AppThemePalette({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.onSecondary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.surface,
    required this.onSurface,
    required this.outline,
    required this.outlineVariant,
    required this.scaffoldBackground,
    required this.appBarBackground,
    required this.navBackground,
    required this.inputFill,
    required this.textMuted,
    required this.hintColor,
    required this.textSecondary,
    required this.fabElevation,
    required this.fabForeground,
    required this.elevatedButtonForeground,
    required this.segmentedUnselectedBackground,
    required this.segmentedSelectedForeground,
    required this.enabledBorder,
    required this.hasSwitchTheme,
    required this.switchTrackSelected,
  });

  /// ColorScheme.primary（dark=品牌亮青 primary / light=深青 primaryLight，保证文字与填充双用途对比度）
  final Color primary;

  /// ColorScheme.onPrimary（dark=black / light=white）
  final Color onPrimary;

  /// ColorScheme.primaryContainer（dark=primary a0.2 / light=primary a0.1）
  final Color primaryContainer;

  /// ColorScheme.onPrimaryContainer（dark=primary / light=primaryLight）
  final Color onPrimaryContainer;

  /// ColorScheme.onSecondary（dark=black / light=white）
  final Color onSecondary;

  /// ColorScheme.secondaryContainer（dark=primary a0.2 / light=primary a0.1）
  final Color secondaryContainer;

  /// ColorScheme.onSecondaryContainer（dark=primary / light=primaryLight）
  final Color onSecondaryContainer;

  /// ColorScheme.surface / cardTheme.color / snackBar、dialog、popupMenu、bottomSheet 背景
  final Color surface;

  /// ColorScheme.onSurface / textTheme 应用色 / appBar 前景与标题色 / snackBar 文字色 /
  /// 对话框标题颜色
  final Color onSurface;

  /// ColorScheme.outline / card、snackBar、dialog、popupMenu 边框 / divider /
  /// switch track 未选中色
  final Color outline;

  /// ColorScheme.outlineVariant（outline 的 a0.5 透明度）
  final Color outlineVariant;

  /// scaffoldBackgroundColor
  final Color scaffoldBackground;

  /// appBarTheme.backgroundColor（canvas a0.95）
  final Color appBarBackground;

  /// bottomNavigationBar / navigationBar 的 backgroundColor（background a0.9 透明度）
  final Color navBackground;

  /// inputDecorationTheme.fillColor
  final Color inputFill;

  /// 输入框 label 色 / 导航栏未选与分段未选前景 / 底部导航未选色 /
  /// switch thumb 未选中色（textMuted 系）
  final Color textMuted;

  /// inputDecorationTheme.hintStyle 色（dark=textMuted a0.7 / light=textMutedLight）
  final Color hintColor;

  /// iconTheme 色
  final Color textSecondary;

  /// FAB elevation（dark=0 / light=2）
  final double fabElevation;

  /// FAB foregroundColor（dark=black / light=black）
  final Color fabForeground;

  /// elevatedButton foregroundColor（dark=black / light=black）
  final Color elevatedButtonForeground;

  /// segmentedButton 未选中背景色
  /// （dark=Colors.black a0.4 / light=DesignColors.inputLight）
  final Color segmentedUnselectedBackground;

  /// segmentedButton 选中时 foregroundColor（dark=black / light=black）
  final Color segmentedSelectedForeground;

  /// 结构差异 5：输入框启用边框色（深色=Colors.white a0.1 / 浅色=borderLight）
  final Color enabledBorder;

  /// 结构差异 6：是否设置 switchTheme（深色=false / 浅色=true）
  final bool hasSwitchTheme;

  /// switchTheme 的轨道选中色（浅色专用：primary a0.3，深色下不使用）
  final Color switchTrackSelected;

  /// 深色主题色板。
  static final AppThemePalette dark = AppThemePalette(
    primary: DesignColors.primary,
    onPrimary: Colors.black,
    primaryContainer: DesignColors.primary.withValues(alpha: 0.2),
    onPrimaryContainer: DesignColors.primary,
    onSecondary: Colors.black,
    secondaryContainer: DesignColors.primary.withValues(alpha: 0.2),
    onSecondaryContainer: DesignColors.primary,
    surface: DesignColors.surfaceDark,
    onSurface: DesignColors.textPrimary,
    outline: DesignColors.borderDark,
    outlineVariant: DesignColors.borderDark.withValues(alpha: 0.5),
    scaffoldBackground: DesignColors.backgroundDark,
    appBarBackground: DesignColors.canvasDark.withValues(alpha: 0.95),
    navBackground: DesignColors.backgroundDark.withValues(alpha: 0.9),
    inputFill: DesignColors.inputDark,
    textMuted: DesignColors.textMuted,
    hintColor: DesignColors.textMuted.withValues(alpha: 0.7),
    textSecondary: DesignColors.textSecondary,
    fabElevation: 0,
    fabForeground: Colors.black,
    elevatedButtonForeground: Colors.black,
    segmentedUnselectedBackground: Colors.black.withValues(alpha: 0.4),
    segmentedSelectedForeground: Colors.black,
    enabledBorder: Colors.white.withValues(alpha: 0.1),
    hasSwitchTheme: false,
    switchTrackSelected: DesignColors.primary.withValues(alpha: 0.3),
  );

  /// 浅色主题色板。
  static final AppThemePalette light = AppThemePalette(
    primary: DesignColors.primaryLight,
    onPrimary: Colors.white,
    primaryContainer: DesignColors.primary.withValues(alpha: 0.1),
    onPrimaryContainer: DesignColors.primaryLight,
    onSecondary: Colors.white,
    secondaryContainer: DesignColors.primary.withValues(alpha: 0.1),
    onSecondaryContainer: DesignColors.primaryLight,
    surface: DesignColors.surfaceLight,
    onSurface: DesignColors.textPrimaryLight,
    outline: DesignColors.borderLight,
    outlineVariant: DesignColors.borderLight.withValues(alpha: 0.5),
    scaffoldBackground: DesignColors.backgroundLight,
    appBarBackground: DesignColors.canvasLight.withValues(alpha: 0.95),
    navBackground: DesignColors.backgroundLight.withValues(alpha: 0.9),
    inputFill: DesignColors.inputLight,
    textMuted: DesignColors.textMutedLight,
    hintColor: DesignColors.textMutedLight,
    textSecondary: DesignColors.textSecondaryLight,
    fabElevation: 2,
    fabForeground: Colors.black,
    elevatedButtonForeground: Colors.black,
    segmentedUnselectedBackground: DesignColors.inputLight,
    segmentedSelectedForeground: Colors.black,
    enabledBorder: DesignColors.borderLight,
    hasSwitchTheme: true,
    switchTrackSelected: DesignColors.primary.withValues(alpha: 0.3),
  );
}
