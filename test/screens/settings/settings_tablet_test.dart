import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/master_detail_view.dart';
import 'package:flutter_muxpod/screens/settings/settings_category.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  group('Settings tablet two-pane', () {
    Future<void> buildTablet(WidgetTester tester) =>
        buildSettingsApp(tester, size: const Size(1280, 800));

    testWidgets('shows master list and initial Display detail', (tester) async {
      await buildTablet(tester);

      // 左栏 4 个分类 + 右栏初始 Display（标题）
      expect(find.text('Display'), findsWidgets); // 左侧磁贴 + 右侧标题
      expect(find.text('Behavior'), findsOneWidget);
      expect(find.text('Connection & Transfer'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);

      // 右栏为初始 Display 的详情
      expect(find.text('Adjust Mode'), findsOneWidget);
    });

    testWidgets('left tap switches the right pane without pushing', (
      tester,
    ) async {
      await buildTablet(tester);

      await tester.tap(find.text('Behavior'));
      await tester.pumpAndSettle();

      // 右栏切换到 Behavior（左侧磁贴 + 右侧标题）
      expect(find.text('Behavior'), findsWidgets);
      await scrollUntilFound(tester, find.text('Custom Buttons'));
      expect(find.text('Custom Buttons'), findsOneWidget);

      // 未发生 push，所以不出现返回按钮
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('keeps per-category scroll positions via IndexedStack', (
      tester,
    ) async {
      await buildTablet(tester);

      // 把初始 Display 向下滚动
      final position = tester
          .state<ScrollableState>(settingsScrollable)
          .position;
      await tester.drag(settingsScrollable, const Offset(0, -300));
      await tester.pump();
      final displayOffset = position.pixels;
      expect(displayOffset, greaterThan(0));

      // 切换到 Behavior → 右栏随之切换（IndexedStack 的显示子项改变）
      await tester.tap(find.text('Behavior'));
      await tester.pumpAndSettle();
      await scrollUntilFound(tester, find.text('Custom Buttons'));
      expect(find.text('Custom Buttons'), findsOneWidget);

      // 回到 Display → 滚动位置被保留
      await tester.tap(find.text('Display'));
      await tester.pumpAndSettle();
      expect(find.text('Adjust Mode'), findsOneWidget);

      final restored = tester
          .state<ScrollableState>(settingsScrollable)
          .position;
      expect(restored.pixels, displayOffset);
    });

    testWidgets('keeps selected category across language/theme changes', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await buildTablet(tester);
      await tester.tap(find.text('Behavior'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsMasterDetailView)),
      );
      expect(
        container.read(settingsCategoryProvider),
        SettingsCategory.behavior,
      );

      // 切换语言（settingsProvider 更新 → sections 重新构建）
      await container.read(settingsProvider.notifier).setLanguage('zh');
      await tester.pumpAndSettle();
      expect(
        container.read(settingsCategoryProvider),
        SettingsCategory.behavior,
      );

      // 切换主题（同样重新构建）
      await container.read(settingsProvider.notifier).setDarkMode(true);
      await tester.pumpAndSettle();
      expect(
        container.read(settingsCategoryProvider),
        SettingsCategory.behavior,
      );
    });
  });
}
