import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  group('Behavior category', () {
    testWidgets('displays Key Overlay toggle', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      // 存在标题（Key Overlay）+ 开关（Key Overlay）共 2 个。
      // 滚动目标用唯一的 'Modifier Keys'（门控内第 1 项）。
      await scrollUntilFound(tester, find.text('Modifier Keys'));
      expect(find.text('Key Overlay'), findsWidgets);
      expect(find.text('Modifier Keys'), findsOneWidget);
    });

    testWidgets('behavior toggles are interactive', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      // Behavior 已重组为 3 个分组 + 1 个扁平项，确认默认 ON 的按键浮层
      // 门控下的 'Modifier Keys' 可以切换开关。
      await scrollUntilFound(tester, find.text('Modifier Keys'));
      final tile = find.ancestor(
        of: find.text('Modifier Keys'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isTrue); // 默认 ON
      expect(tile, findsOneWidget);
    });

    // inventory: TEST-SETTINGS-UI-001
    testWidgets('displays Scroll Send Input setting', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Scroll Send Input'));
      expect(find.text('Scroll Send Input'), findsOneWidget);
      expect(find.text('Wheel (mouse scroll)'), findsOneWidget);
    });

    // inventory: TEST-SETTINGS-UI-002
    testWidgets('Scroll Send Input picker selects Key', (tester) async {
      // setter 会通过 _saveSetting 写入 SharedPreferences，所以要 mock
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Scroll Send Input'));
      await tester.tap(find.text('Scroll Send Input'));
      await tester.pumpAndSettle();

      // SimpleDialog 内的选项（不使用 RadioListTile，采用 ListTile 方式）
      expect(find.text('Wheel'), findsOneWidget);
      expect(find.text('Key'), findsOneWidget);

      await tester.tap(find.text('Key'));
      await tester.pumpAndSettle();

      expect(find.text('Key (Page Up / Page Down)'), findsOneWidget);
    });

    // inventory: TEST-SETTINGS-UI-003
    testWidgets('hides fallback note by default (wheel verified)', (
      tester,
    ) async {
      // wheelSendVerifiedProvider 默认为 true（Phase 0 实测 B1/B2 已 PASS）
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Scroll Send Input'));
      expect(
        find.text('Wheel send is unverified; falling back to key send.'),
        findsNothing,
      );
    });

    // inventory: TEST-SETTINGS-UI-004
    testWidgets('displays fallback note when wheel is unverified', (
      tester,
    ) async {
      // riverpod 3.x 不公开 export Override 类型，
      // 所以在测试侧直接构建 ProviderScope 来 override。
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [wheelSendVerifiedProvider.overrideWith((ref) => false)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await openCategory(tester, 'Behavior');

      await scrollUntilFound(
        tester,
        find.text('Wheel send is unverified; falling back to key send.'),
      );
      expect(
        find.text('Wheel send is unverified; falling back to key send.'),
        findsOneWidget,
      );
    });

    // inventory: TEST-SETTINGS-UI-005
    testWidgets('displays Invert Scroll Send Direction toggle', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Invert Scroll Send Direction'));
      expect(find.text('Invert Scroll Send Direction'), findsOneWidget);

      final tile = find.ancestor(
        of: find.text('Invert Scroll Send Direction'),
        matching: find.byType(SwitchListTile),
      );
      expect(tile, findsOneWidget);
    });

    // inventory: TEST-SETTINGS-UI-007
    testWidgets('displays Fit terminal on Scroll Send toggle', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Fit terminal on Scroll Send'));
      expect(find.text('Fit terminal on Scroll Send'), findsOneWidget);

      final tile = find.ancestor(
        of: find.text('Fit terminal on Scroll Send'),
        matching: find.byType(SwitchListTile),
      );
      expect(tile, findsOneWidget);
    });

    // inventory: TEST-SETTINGS-UI-008
    testWidgets('fit toggle is interactive', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Fit terminal on Scroll Send'));
      final tile = find.ancestor(
        of: find.text('Fit terminal on Scroll Send'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);

      // 完全滚动到屏幕内，保证点击中心落在画面内
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();

      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    });

    // inventory: TEST-SETTINGS-UI-006
    testWidgets('invert toggle is interactive', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('Invert Scroll Send Direction'));
      final tile = find.ancestor(
        of: find.text('Invert Scroll Send Direction'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);

      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    });

    testWidgets('CJK Mode toggle is hidden on non-iOS platforms', (
      tester,
    ) async {
      await buildSettingsApp(tester, platform: TargetPlatform.android);
      await openCategory(tester, 'Behavior');

      // 即使滚动到 Behavior 末尾项，也不出现 CJK Mode
      await scrollUntilFound(tester, find.text('Fit terminal on Scroll Send'));
      expect(find.text('CJK Mode'), findsNothing);
    });

    testWidgets('CJK Mode toggle is shown and interactive on iOS', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester, platform: TargetPlatform.iOS);
      await openCategory(tester, 'Behavior');

      await scrollUntilFound(tester, find.text('CJK Mode'));
      final tile = find.ancestor(
        of: find.text('CJK Mode'),
        matching: find.byType(SwitchListTile),
      );
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);

      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();

      await tester.tap(tile);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_cjk_mode'), isTrue);
    });

    testWidgets(
      'Keep Keyboard on Enter toggle is shown and interactive (Android)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await buildSettingsApp(tester);
        await openCategory(tester, 'Behavior');

        // 全平台显示（软键盘问题在 iOS/Android 上都存在）
        await scrollUntilFound(
          tester,
          find.text('Keep Keyboard Open on Enter'),
        );
        final tile = find.ancestor(
          of: find.text('Keep Keyboard Open on Enter'),
          matching: find.byType(SwitchListTile),
        );
        expect(tile, findsOneWidget);
        // 默认是 ON
        expect(tester.widget<SwitchListTile>(tile).value, isTrue);

        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();

        await tester.tap(tile);
        await tester.pumpAndSettle();

        expect(tester.widget<SwitchListTile>(tile).value, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('settings_keep_keyboard_on_enter'), isFalse);
      },
    );

    testWidgets(
      'Keep Keyboard on Enter toggle is shown and interactive (iOS)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await buildSettingsApp(tester, platform: TargetPlatform.iOS);
        await openCategory(tester, 'Behavior');

        await scrollUntilFound(
          tester,
          find.text('Keep Keyboard Open on Enter'),
        );
        final tile = find.ancestor(
          of: find.text('Keep Keyboard Open on Enter'),
          matching: find.byType(SwitchListTile),
        );
        expect(tile, findsOneWidget);
        expect(tester.widget<SwitchListTile>(tile).value, isTrue);

        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();

        await tester.tap(tile);
        await tester.pumpAndSettle();

        expect(tester.widget<SwitchListTile>(tile).value, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('settings_keep_keyboard_on_enter'), isFalse);
      },
    );

    // R-T1: 按键浮层门控回归（锁定从 Display 移到 Behavior 后分组不被破坏）
    // inventory: TEST-SETTINGS-V2-RT1
    testWidgets('Key Overlay gate hides child items when OFF (R-T1)', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Behavior');

      // 默认 ON → 门控下 5 项都会显示
      await scrollUntilFound(tester, find.text('Overlay Position'));
      expect(find.text('Modifier Keys'), findsOneWidget);
      expect(find.text('Overlay Position'), findsOneWidget);

      // 切到 OFF（与标题同名，所以用 SwitchListTile 定位）
      final koSwitch = find.widgetWithText(SwitchListTile, 'Key Overlay');
      await tester.ensureVisible(koSwitch);
      await tester.pumpAndSettle();
      await tester.tap(koSwitch);
      await tester.pumpAndSettle();

      // 先滚动到阳性锚点（输入分组的 Custom Buttons），
      // 再确认门控下 5 项都不显示（避免 lazy 构建造成的假阴性）
      await scrollUntilFound(tester, find.text('Custom Buttons'));
      expect(find.text('Modifier Keys'), findsNothing);
      expect(find.text('Special Keys'), findsNothing);
      expect(find.text('Arrow Keys'), findsNothing);
      expect(find.text('Shortcut Keys'), findsNothing);
      expect(find.text('Overlay Position'), findsNothing);

      // 再次 ON → 恢复显示
      await scrollUntilFound(
        tester,
        find.widgetWithText(SwitchListTile, 'Key Overlay'),
      );
      await tester.tap(find.widgetWithText(SwitchListTile, 'Key Overlay'));
      await tester.pumpAndSettle();
      await scrollUntilFound(tester, find.text('Overlay Position'));
      expect(find.text('Overlay Position'), findsOneWidget);
    });

    // R-T4: Behavior 分组相对顺序回归（锁定 build 顺序与 descriptor 的双重管理）
    // inventory: TEST-SETTINGS-V2-RT4
    testWidgets('Behavior group headers are in relative order (R-T4)', (
      tester,
    ) async {
      // 用能容纳全部项的高度，避免滚动
      await buildSettingsApp(tester, size: const Size(390, 2000));
      await openCategory(tester, 'Behavior');

      final dyKeyOverlay = tester.getTopLeft(find.text('Key Overlay').first).dy;
      final dyInput = tester.getTopLeft(find.text('Input')).dy;
      final dyScrollSend = tester.getTopLeft(find.text('Scroll Send')).dy;
      final dyInvert = tester
          .getTopLeft(find.text('Invert Pane Navigation'))
          .dy;

      expect(dyKeyOverlay, lessThan(dyInput));
      expect(dyInput, lessThan(dyScrollSend));
      // 扁平的窗格反转项在最后
      expect(dyScrollSend, lessThan(dyInvert));
      expect(find.text('Custom Buttons'), findsOneWidget);
      expect(find.text('Invert Pane Navigation'), findsOneWidget);
    });
  });
}
