import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

/// 调色板化（app_theme_palette.dart）编码的 6 处结构差异与
/// 主要颜色的回归测试。
///
/// 对应设计文档 ansi-herdr-theme.md §2.3 / §7-R3。
/// 等价性（HEAD 逐字 builder 与新 builder 的 diff 为零）已在迁移时用临时测试
/// 确认过。这里用于在将来编辑调色板时发现「结构差异搞错」的问题。
void main() {
  // 构建 AppTheme.dark/light 时会触发 GoogleFonts 的字体加载（引用 AssetManifest），
  // 所以即使是 plain test 也要先初始化 ServicesBinding。
  // （既有 app_theme_test 在注册 testWidgets 时会做同名初始化）
  TestWidgetsFlutterBinding.ensureInitialized();

  group('结构差异（dark/light 在取值与有无上不同的 6 处）', () {
    test('1. FAB elevation: dark=0 / light=2', () {
      expect(AppTheme.dark.floatingActionButtonTheme.elevation, 0);
      expect(AppTheme.light.floatingActionButtonTheme.elevation, 2);
    });

    test(
      '2. FAB foregroundColor: dark=black / light=black（亮青底配黑字对比度 9.46:1）',
      () {
        expect(
          AppTheme.dark.floatingActionButtonTheme.foregroundColor,
          Colors.black,
        );
        expect(
          AppTheme.light.floatingActionButtonTheme.foregroundColor,
          Colors.black,
        );
      },
    );

    test(
      '3. elevatedButton foregroundColor: dark=black / light=black（亮青底配黑字）',
      () {
        expect(
          AppTheme.dark.elevatedButtonTheme.style!.foregroundColor?.resolve(
            const <WidgetState>{},
          ),
          Colors.black,
        );
        expect(
          AppTheme.light.elevatedButtonTheme.style!.foregroundColor?.resolve(
            const <WidgetState>{},
          ),
          Colors.black,
        );
      },
    );

    test('4. segmentedButton 未选中背景: dark=black a0.4 / light=inputLight', () {
      final darkBg = AppTheme.dark.segmentedButtonTheme.style!.backgroundColor!
          .resolve(const <WidgetState>{});
      final lightBg = AppTheme
          .light
          .segmentedButtonTheme
          .style!
          .backgroundColor!
          .resolve(const <WidgetState>{});
      expect(darkBg, Colors.black.withValues(alpha: 0.4));
      expect(lightBg, DesignColors.inputLight);
      expect(darkBg, isNot(lightBg));
    });

    test('5. enabledBorder: dark=white a0.1 / light=borderLight', () {
      final darkBorder =
          AppTheme.dark.inputDecorationTheme.enabledBorder
              as OutlineInputBorder;
      final lightBorder =
          AppTheme.light.inputDecorationTheme.enabledBorder
              as OutlineInputBorder;
      expect(darkBorder.borderSide.color, Colors.white.withValues(alpha: 0.1));
      expect(lightBorder.borderSide.color, DesignColors.borderLight);
    });

    test('6. switchTheme: dark 无 / light 有', () {
      // dark 未指定 → 保持 ThemeData 默认值（const SwitchThemeData）。
      expect(AppTheme.dark.switchTheme, const SwitchThemeData());
      final lightSwitch = AppTheme.light.switchTheme;
      expect(lightSwitch, isNot(const SwitchThemeData()));
      expect(
        lightSwitch.thumbColor?.resolve(const {WidgetState.selected}),
        DesignColors.primaryLight,
      );
      expect(
        lightSwitch.trackColor?.resolve(const {WidgetState.selected}),
        DesignColors.primary.withValues(alpha: 0.3),
      );
    });
  });

  test('主要颜色: scheme 与子主题的暗/明组合符合预期值', () {
    final dark = AppTheme.dark;
    final light = AppTheme.light;

    // ColorScheme
    expect(dark.colorScheme.onPrimary, Colors.black);
    expect(light.colorScheme.onPrimary, Colors.white);
    expect(
      dark.colorScheme.primaryContainer,
      DesignColors.primary.withValues(alpha: 0.2),
    );
    expect(
      light.colorScheme.primaryContainer,
      DesignColors.primary.withValues(alpha: 0.1),
    );
    expect(dark.colorScheme.surface, DesignColors.surfaceDark);
    expect(light.colorScheme.surface, DesignColors.surfaceLight);
    expect(dark.colorScheme.onSurface, DesignColors.textPrimary);
    expect(light.colorScheme.onSurface, DesignColors.textPrimaryLight);
    expect(dark.colorScheme.outline, DesignColors.borderDark);
    expect(light.colorScheme.outline, DesignColors.borderLight);

    // 子主题
    expect(dark.scaffoldBackgroundColor, DesignColors.backgroundDark);
    expect(light.scaffoldBackgroundColor, DesignColors.backgroundLight);
    expect(
      dark.floatingActionButtonTheme.backgroundColor,
      DesignColors.primary,
    );
    expect(
      light.floatingActionButtonTheme.backgroundColor,
      DesignColors.primary,
    );
    expect(dark.iconTheme.color, DesignColors.textSecondary);
    expect(light.iconTheme.color, DesignColors.textSecondaryLight);
    expect(
      dark.appBarTheme.backgroundColor,
      DesignColors.canvasDark.withValues(alpha: 0.95),
    );
    expect(
      light.appBarTheme.backgroundColor,
      DesignColors.canvasLight.withValues(alpha: 0.95),
    );
    expect(dark.inputDecorationTheme.fillColor, DesignColors.inputDark);
    expect(light.inputDecorationTheme.fillColor, DesignColors.inputLight);
  });
}
