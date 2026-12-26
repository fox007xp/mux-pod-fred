import 'package:flutter/material.dart';
import 'package:flutter_muxpod/screens/settings/widgets/settings_section_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  group('Display category', () {
    testWidgets('displays Adjust Mode setting', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Adjust Mode'));
      expect(find.text('Adjust Mode'), findsOneWidget);
      expect(find.text('Auto Fit'), findsOneWidget);
    });

    testWidgets('displays Language setting and opens the picker', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Language'));
      expect(find.text('Language'), findsOneWidget);
      // 默认值是 'system'，因此显示带说明的文字
      expect(find.text('System (follow device)'), findsOneWidget);

      await tester.tap(find.text('Language'));
      await tester.pumpAndSettle();

      // 3 选项对话框
      expect(find.text('System'), findsOneWidget);
      expect(find.text('简体中文'), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
    });

    testWidgets('displays Keep Screen On toggle', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Keep Screen On'));
      expect(find.text('Keep Screen On'), findsOneWidget);
    });

    testWidgets('Keep Screen On toggle is interactive', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Keep Screen On'));
      final tile = find.ancestor(
        of: find.text('Keep Screen On'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isTrue); // 既定 ON

      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    });

    testWidgets('displays experimental Herdr caret position toggle', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(
        tester,
        find.text('Experimental: Herdr caret position'),
      );
      expect(find.text('Experimental: Herdr caret position'), findsOneWidget);
    });

    testWidgets('experimental Herdr caret position toggle is interactive', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(
        tester,
        find.text('Experimental: Herdr caret position'),
      );
      final tile = find.ancestor(
        of: find.text('Experimental: Herdr caret position'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isFalse); // 既定 OFF

      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    });

    testWidgets('displays Screen Orientation setting and opens picker', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Screen Orientation'));
      expect(find.text('Screen Orientation'), findsOneWidget);

      await tester.tap(find.text('Screen Orientation'));
      await tester.pumpAndSettle();
      // 当前策略文字可能同时出现在设置项副标题与弹窗内，故用 findsWidgets
      expect(find.text('Portrait'), findsWidgets);
      expect(find.text('Landscape'), findsOneWidget);
      expect(find.text('Auto (follow device)'), findsWidgets);
      expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    });

    testWidgets('displays Max Refresh Rate setting and opens picker', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      await scrollUntilFound(tester, find.text('Max Refresh Rate'));
      expect(find.text('Max Refresh Rate'), findsOneWidget);

      await tester.tap(find.text('Max Refresh Rate'));
      await tester.pumpAndSettle();
      // 当前策略文字可能同时出现在设置项副标题与弹窗内，故用 findsWidgets
      expect(find.text('Auto (highest)'), findsWidgets);
      expect(find.text('120 Hz'), findsOneWidget);
      expect(find.byType(RadioListTile<String>), findsNWidgets(4));
    });

    // R-T2：Display 下「屏幕」分组的存在及相对顺序回归
    // inventory: TEST-SETTINGS-V2-RT2
    testWidgets('Screen group exists after Appearance/Terminal (R-T2)', (
      tester,
    ) async {
      // 测试区域高度足以容纳所有项目，无需滚动即可点击
      await buildSettingsApp(tester, size: const Size(390, 1600));
      await openCategory(tester, 'Display');

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Terminal'), findsOneWidget);
      expect(find.text('Screen'), findsOneWidget);

      final dyAppearance = tester.getTopLeft(find.text('Appearance')).dy;
      final dyTerminal = tester.getTopLeft(find.text('Terminal')).dy;
      final dyScreen = tester.getTopLeft(find.text('Screen')).dy;
      expect(dyAppearance, lessThan(dyTerminal));
      expect(dyTerminal, lessThan(dyScreen));

      expect(find.text('Keep Screen On'), findsOneWidget);
      expect(find.text('Screen Orientation'), findsOneWidget);
      expect(find.text('Max Refresh Rate'), findsOneWidget);
    });

    // R-T3：新分组标题以 Semantics isHeader（SettingsSectionHeader）渲染
    // inventory: TEST-SETTINGS-V2-RT3
    testWidgets('Screen group header is a semantics header (R-T3)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await buildSettingsApp(tester, size: const Size(390, 1600));
      await openCategory(tester, 'Display');

      final heading = find.descendant(
        of: find.byType(SettingsSectionHeader),
        matching: find.text('Screen'),
      );
      expect(tester.getSemantics(heading).flagsCollection.isHeader, isTrue);
      handle.dispose();
    });
  });
}
