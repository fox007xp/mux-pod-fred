import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_theme_palette.dart';
import 'app_text_theme.dart';
import 'design_colors.dart';

/// 根据调色板与 Brightness 构建单一的 ThemeData。
///
/// dark / light 的差异全部数据化在 [AppThemePalette] 中，
/// 构建器本体只有一套（消除过去 85% 的重复）。
/// 只有「M3 的 ColorScheme 预设选择」（因下述原因必须分支）和
/// switchTheme 的有无（结构差异 6）两处分支:
/// - [ColorScheme.dark] 与 [ColorScheme.light] 未指定字段的默认值
///   不同，因此即使显式参数相同，预设选择也必须分支。
class AppThemeBuilder {
  AppThemeBuilder._();

  /// 根据调色板与明暗构建 ThemeData。
  static ThemeData build(AppThemePalette palette, Brightness brightness) {
    // 若不设置，SDK 会用 secondary（即 primary）顶替，导致 M3 的 track 色
    // （secondaryContainer）与 indicator（primary）同色，
    // LinearProgressIndicator 的进度无法辨认，因此显式设置。
    final colorScheme = brightness == Brightness.dark
        ? ColorScheme.dark(
            primary: DesignColors.primary,
            onPrimary: palette.onPrimary,
            primaryContainer: palette.primaryContainer,
            onPrimaryContainer: palette.onPrimaryContainer,
            secondary: DesignColors.primary,
            onSecondary: palette.onSecondary,
            secondaryContainer: palette.secondaryContainer,
            onSecondaryContainer: palette.onSecondaryContainer,
            surface: palette.surface,
            onSurface: palette.onSurface,
            error: DesignColors.error,
            onError: Colors.white,
            outline: palette.outline,
            outlineVariant: palette.outlineVariant,
          )
        : ColorScheme.light(
            primary: palette.primary,
            onPrimary: palette.onPrimary,
            primaryContainer: palette.primaryContainer,
            onPrimaryContainer: palette.onPrimaryContainer,
            secondary: DesignColors.primary,
            onSecondary: palette.onSecondary,
            secondaryContainer: palette.secondaryContainer,
            onSecondaryContainer: palette.onSecondaryContainer,
            surface: palette.surface,
            onSurface: palette.onSurface,
            error: DesignColors.error,
            onError: Colors.white,
            outline: palette.outline,
            outlineVariant: palette.outlineVariant,
          );

    final theme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.scaffoldBackground,
      textTheme: AppTextTheme.spaceGrotesk.apply(
        bodyColor: palette.onSurface,
        displayColor: palette.onSurface,
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: palette.appBarBackground,
        foregroundColor: palette.onSurface,
        titleTextStyle: GoogleFonts.spaceGrotesk(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: palette.onSurface,
          letterSpacing: -0.5,
        ),
        surfaceTintColor: Colors.transparent,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: DesignColors.primary,
        foregroundColor: palette.fabForeground,
        elevation: palette.fabElevation,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        extendedTextStyle: GoogleFonts.spaceGrotesk(
          fontWeight: FontWeight.w700,
          fontSize: 16,
          letterSpacing: -0.5,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.outline),
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.inputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: palette.enabledBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: palette.primary),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: DesignColors.error),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        labelStyle: TextStyle(color: palette.textMuted),
        hintStyle: TextStyle(color: palette.hintColor),
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: palette.navBackground,
        selectedItemColor: palette.primary,
        unselectedItemColor: palette.textMuted,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        selectedLabelStyle: GoogleFonts.spaceGrotesk(
          fontSize: 10,
          fontWeight: FontWeight.w500,
        ),
        unselectedLabelStyle: GoogleFonts.spaceGrotesk(
          fontSize: 10,
          fontWeight: FontWeight.w500,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.navBackground,
        indicatorColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return GoogleFonts.spaceGrotesk(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: palette.primary,
            );
          }
          return GoogleFonts.spaceGrotesk(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: palette.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: palette.primary);
          }
          return IconThemeData(color: palette.textMuted);
        }),
      ),
      dividerTheme: DividerThemeData(color: palette.outline, thickness: 1),
      iconTheme: IconThemeData(color: palette.textSecondary),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primary,
          textStyle: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w600),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: DesignColors.primary,
          foregroundColor: palette.elevatedButtonForeground,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return DesignColors.primary;
            }
            return palette.segmentedUnselectedBackground;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return palette.segmentedSelectedForeground;
            }
            return palette.textMuted;
          }),
          side: WidgetStateProperty.all(BorderSide.none),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface,
        contentTextStyle: GoogleFonts.spaceGrotesk(color: palette.onSurface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.outline),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.outline),
        ),
        titleTextStyle: GoogleFonts.spaceGrotesk(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: palette.onSurface,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: palette.outline),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
    );
    // 结构差异 6: switchTheme 只在 light 下设置（dark 下保持 ThemeData 默认的
    // const SwitchThemeData()）。
    if (!palette.hasSwitchTheme) {
      return theme;
    }
    return theme.copyWith(
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.primary;
          }
          return palette.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return palette.switchTrackSelected;
          }
          return palette.outline;
        }),
      ),
    );
  }
}
