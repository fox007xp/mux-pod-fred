import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  group('Settings navigation', () {
    testWidgets('displays Settings title', (tester) async {
      await buildSettingsApp(tester);

      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('displays the four categories', (tester) async {
      await buildSettingsApp(tester);

      expect(find.text('Display'), findsOneWidget);
      expect(find.text('Behavior'), findsOneWidget);
      expect(find.text('Connection & Transfer'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
    });

    testWidgets('opens a category detail and returns to the list', (
      tester,
    ) async {
      await buildSettingsApp(tester);

      await openCategory(tester, 'Display');

      // 在详情 AppBar 与 body 头部两处显示
      expect(find.text('Display'), findsWidgets);

      await tester.pageBack();
      await tester.pumpAndSettle();

      // 返回列表
      expect(find.text('Display'), findsOneWidget);
      expect(find.text('Behavior'), findsOneWidget);
      expect(find.text('Connection & Transfer'), findsOneWidget);
    });

    // inventory: TEST-SETTINGS-SCROLL-POSITION-001（S-6）
    testWidgets('keeps the list scroll position after push and back', (
      tester,
    ) async {
      // 用较短的视口强制列表滚动
      await buildSettingsApp(tester, size: const Size(390, 350));

      final listScrollable = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(listScrollable).position;
      expect(position.pixels, 0);

      await tester.scrollUntilVisible(
        find.text('About'),
        100,
        scrollable: listScrollable,
      );
      await tester.pump();
      final scrolledPixels = position.pixels;
      expect(scrolledPixels, greaterThan(0));

      // push 到详情
      await openCategory(tester, 'About');
      expect(find.text('Version'), findsOneWidget);

      // 返回 → 因列表路由仍存活，滚动位置被保留
      await tester.pageBack();
      await tester.pumpAndSettle();

      final after = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(after.pixels, scrolledPixels);
    });

    testWidgets('displays Chinese category names', (tester) async {
      await buildSettingsApp(tester, locale: const Locale('zh'));

      expect(find.text('显示'), findsOneWidget);
      expect(find.text('行为'), findsOneWidget);
      expect(find.text('连接与传输'), findsOneWidget);
      expect(find.text('关于'), findsOneWidget);
    });
  });
}
