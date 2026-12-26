import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

/// 主题配色方案的回归测试。
///
/// 背景: 在不设置 secondaryContainer 的情况下创建 ColorScheme.dark/light 时，
/// SDK 会用 `secondaryContainer => _secondaryContainer ?? secondary`
/// 代替 secondary（本应用中与 primary 同色）。
/// M3 的 LinearProgressIndicator 用 secondaryContainer 作为 track 颜色，
/// 结果 track（未进行）与 indicator（进行）变成同色，
/// 传输进度变得无法辨认（在验证 Issue #41 时发现）。
void main() {
  test('dark: secondaryContainer 与 primary 色调不同（track 可辨认）', () {
    final scheme = AppTheme.dark.colorScheme;

    expect(scheme.secondary, DesignColors.primary);
    expect(
      scheme.secondaryContainer,
      isNot(DesignColors.primary),
      reason:
          'secondaryContainer 与 primary 同色时 LinearProgressIndicator '
          '的 track 与 indicator 无法区分，进度不可见',
    );
    // 应为半透明且颜色来源于 primary
    expect((scheme.secondaryContainer.a * 255).round(), lessThan(255));
  });

  test('light: secondaryContainer 与 primary 色调不同（track 可辨认）', () {
    final scheme = AppTheme.light.colorScheme;

    expect(scheme.secondary, DesignColors.primary);
    expect(
      scheme.secondaryContainer,
      isNot(DesignColors.primary),
      reason:
          'secondaryContainer 与 primary 同色时 LinearProgressIndicator '
          '的 track 与 indicator 无法区分，进度不可见',
    );
    expect((scheme.secondaryContainer.a * 255).round(), lessThan(255));
  });

  testWidgets('LinearProgressIndicator 的 track 颜色不会与 indicator 同色', (
    tester,
  ) async {
    // 用 AppTheme.dark 绘制 value=0.3 的进度条，验证 track（未进行部分）的颜色
    // 与 indicator（primary）不同；不通过自定义绘制结果，
    // 而是通过主题验证（因为绘制颜色在 painter 内部决定，
    // 这里确认主题层面的保证）。
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark, home: const Scaffold()),
    );
    final scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    expect(scheme.secondaryContainer, isNot(scheme.primary));
  });
}
