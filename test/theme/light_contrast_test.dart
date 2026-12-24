import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar_buttons.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar_tool_buttons.dart';

/// 浅色主题对比度回归测试（WCAG AA：正文与按钮文字 ≥ 4.5:1）。
///
/// 背景：原浅色色板中品牌亮青（#00C0D1）配白字仅 2.22:1、textMutedLight（#9CA3AF）
/// 在浅底上 2.43~2.54:1、修饰键青字在浅灰键帽上 1.79:1。真机像素测量确认多处不足，
/// 此处用公式与 Flutter 官方 guideline 双重固化达标下限。
double relativeLuminance(Color color) {
  double lin(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(color.r) + 0.7152 * lin(color.g) + 0.0722 * lin(color.b);
}

double contrastRatio(Color a, Color b) {
  final la = relativeLuminance(a);
  final lb = relativeLuminance(b);
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('浅色主题 token 配对 WCAG 对比度 ≥ 4.5:1', () {
    final light = AppTheme.light;

    final pairs = <String, (Color, Color)>{
      'onPrimary / primary': (
        light.colorScheme.onPrimary,
        light.colorScheme.primary,
      ),
      'onPrimaryContainer / primaryContainer（合成到页面底色后）': (
        light.colorScheme.onPrimaryContainer,
        _composite(
          light.colorScheme.primaryContainer,
          light.colorScheme.primaryContainer.a,
          light.scaffoldBackgroundColor,
        ),
      ),
      'elevatedButton 前景 / 品牌亮青底': (
        light.elevatedButtonTheme.style!.foregroundColor!.resolve(const {})!,
        DesignColors.primary,
      ),
      'FAB 前景 / 品牌亮青底': (
        light.floatingActionButtonTheme.foregroundColor!,
        DesignColors.primary,
      ),
      'segmented 选中前景 / 品牌亮青底': (
        light.segmentedButtonTheme.style!.foregroundColor!.resolve({
          WidgetState.selected,
        })!,
        DesignColors.primary,
      ),
      'segmented 非选中前景 / 非选中底': (
        light.segmentedButtonTheme.style!.foregroundColor!.resolve(const {})!,
        light.segmentedButtonTheme.style!.backgroundColor!.resolve(const {})!,
      ),
      'textButton 前景 / 页面底色': (
        light.textButtonTheme.style!.foregroundColor!.resolve(const {})!,
        light.scaffoldBackgroundColor,
      ),
      'input label / inputFill': (
        light.inputDecorationTheme.labelStyle!.color!,
        light.inputDecorationTheme.fillColor!,
      ),
      'input hint / inputFill': (
        light.inputDecorationTheme.hintStyle!.color!,
        light.inputDecorationTheme.fillColor!,
      ),
      'textMutedLight / surfaceLight': (
        DesignColors.textMutedLight,
        DesignColors.surfaceLight,
      ),
      'textMutedLight / 键帽浅灰': (
        DesignColors.textMutedLight,
        DesignColors.keyBackgroundLight,
      ),
      'primaryLight / 键帽浅灰（修饰键未选中）': (
        DesignColors.primaryLight,
        DesignColors.keyBackgroundLight,
      ),
      '白色 / primaryLight（修饰键选中）': (Colors.white, DesignColors.primaryLight),
      'secondaryTextLight / S-RET 浅琥珀底': (
        DesignColors.secondaryTextLight,
        DesignColors.keySretBackgroundLight,
      ),
      'primaryLight / RET 浅青底': (
        DesignColors.primaryLight,
        DesignColors.keyRetBackgroundLight,
      ),
      'successTextLight / 直接输入浅绿底': (
        DesignColors.successTextLight,
        DesignColors.keyActiveBackgroundLight,
      ),
      'errorTextLight / surfaceLight': (
        DesignColors.errorTextLight,
        DesignColors.surfaceLight,
      ),
    };

    for (final entry in pairs.entries) {
      test(entry.key, () {
        final ratio = contrastRatio(entry.value.$1, entry.value.$2);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason: '${entry.key} 实测对比度 ${ratio.toStringAsFixed(2)}:1 < 4.5:1',
        );
      });
    }
  });

  testWidgets('浅色下修饰键/RET/S-RET/Cmd/直接输入按钮满足 textContrastGuideline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Wrap(
            children: [
              const SpecialKeyButton(
                label: 'ESC',
                onTap: _noop,
                hapticFeedback: false,
                width: 56,
              ),
              ModifierButton(
                label: 'CTRL',
                isPressed: false,
                onPressed: _noop,
                hapticFeedback: false,
                width: 56,
              ),
              ModifierButton(
                label: 'ALT',
                isPressed: true,
                onPressed: _noop,
                hapticFeedback: false,
                width: 56,
              ),
              ShiftEnterKeyButton(
                onTap: _noop,
                hapticFeedback: false,
                width: 64,
              ),
              EnterKeyButton(onTap: _noop, hapticFeedback: false, width: 64),
              CmdInputButton(onTap: _noop),
              const DirectInputToggleButton(
                isEnabled: true,
                onTap: _noop,
                hapticFeedback: false,
              ),
              const DirectInputToggleButton(
                isEnabled: false,
                onTap: _noop,
                hapticFeedback: false,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '测试布局自身不应有异常');

    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });
}

Color _composite(Color fg, double alpha, Color bg) {
  return Color.from(
    alpha: 1.0,
    red: fg.r * alpha + bg.r * (1 - alpha),
    green: fg.g * alpha + bg.g * (1 - alpha),
    blue: fg.b * alpha + bg.b * (1 - alpha),
  );
}

void _noop() {}
