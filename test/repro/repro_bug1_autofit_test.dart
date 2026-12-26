// Repro：Bug 1 AutoFit 模式无法正常工作
//
// 再現条件:
// - herdr 后端连接时，HerdrPaneContentReader 使用 MultiplexerPaneSnapshot 的
//   不设置 width/height（即保持 0 返回）
// - terminal_screen.dart 的 `w > 0 && h > 0` 守卫（L1524-1530）被跳过，
//   paneWidth 保持默认值 80 不变
// - FontCalculator.calculate 将 paneCharWidth <= 0 按 defaultPaneWidth (80)
//   回退处理（L39-47）
// → AutoFit（按屏幕宽度调整字号）始终按 paneWidth=80 计算，
//   实际窗格宽度不是 80 时无法得到正确字号
//
// 期望的正确行为：按真实窗格宽度（字符格数）计算字号
// 实际表现（Bug）：固定按 paneWidth=80 计算
@Tags(['repro'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/font_calculator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Repro BUG-1：herdr 下 AutoFit 固定按 paneWidth=80 计算', () {
    const screenWidth = 400.0; // 与测试脚手架相同的屏幕宽度
    const minFontSize = 4.0; // 特意取较低的最小值以避免触发下限钳制
    const fontFamily = 'JetBrains Mono';

    test('实际窗格宽 120 时字号与宽 80 时不同'
        '（herdr 中不会出现这个差异）', () {
      final forWidePane = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: 120, // 真实窗格宽度（例如宽屏下的 herdr pane）
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );
      final forHerdr = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: 0, // herdr 返回的 width（= 未知）
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );

      // herdr 中 width=0 会回退为 80，因此
      // 得到与「实际窗格宽 120」不同的结果。
      expect(
        forHerdr.fontSize,
        isNot(equals(forWidePane.fontSize)),
        reason:
            'Bug：herdr 中 paneWidth=0 回退为 80，'
            '与实际窗格宽 120 的 AutoFit 结果不一致',
      );
    });

    test('herdr 的 width=0 与 defaultPaneWidth(80) 结果一致'
        '（= 实际窗格宽度信息完全没被 AutoFit 使用）', () {
      final forZero = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: 0, // herdr 的 snapshot.width
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );
      final forDefault = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: FontCalculator.defaultPaneWidth, // 80
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );

      expect(forZero.fontSize, equals(forDefault.fontSize));
      expect(forZero.needsScroll, equals(forDefault.needsScroll));
    });

    test('屏幕宽度相同时，paneCharWidth 不同应导致 AutoFit 结果不同'
        '（herdr 中 paneCharWidth 恒为 80 所以不变）', () {
      final narrow = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: 40,
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );
      final herdr = FontCalculator.calculate(
        screenWidth: screenWidth,
        paneCharWidth: 0, // → 回退为 80
        fontFamily: fontFamily,
        minFontSize: minFontSize,
      );

      // 实际窗格宽 40 时本应得到比宽 80 更大的字号，但
      // herdr 中 width=0 → 80，因此不会得到「40 的结果」。
      expect(
        herdr.fontSize,
        isNot(equals(narrow.fontSize)),
        reason: 'Bug：窗格宽 40 的 AutoFit 结果与 herdr(width=0) 不一致',
      );
    });
  });
}
