// 搜索结果点击 → 分类详情滚动到对应设置项（Task 10B、审计项 20）的测试。
//
// - 点击搜索结果：详情打开，目标项落在滚动区域的可见范围内
// - 从分类列表进入（没有目标项）：不滚动
// - 目标项不在树里（条件显示的项）：不报错，也不滚动
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  Future<void> typeQuery(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
  }

  /// 分类详情的滚动位置。
  double scrollOffset(WidgetTester tester) =>
      tester.state<ScrollableState>(settingsScrollable).position.pixels;

  /// 校验 [item] 的矩形落在滚动区域（`settingsScrollArea`）的可见范围内
  /// （容忍小数舍入误差）。
  void expectInsideScrollArea(WidgetTester tester, Finder item) {
    const epsilon = 0.01;
    final viewport = tester.getRect(settingsScrollArea);
    final rect = tester.getRect(item);
    expect(rect.top, greaterThanOrEqualTo(viewport.top - epsilon));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom + epsilon));
  }

  group('Search result scroll to item', () {
    testWidgets('tapping a result scrolls the detail to the item', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'refresh');

      // 点击搜索结果（Display 分类末尾的项）
      await tester.tap(find.text('Max Refresh Rate'));
      await tester.pumpAndSettle();

      // 详情打开，目标项已滚进可见范围
      final item = find.byKey(const ValueKey('maxRefreshRate'));
      expect(item, findsOneWidget);
      expectInsideScrollArea(tester, item);
      // 确实发生了滚动（首项 Theme 已滚出屏幕）
      expect(scrollOffset(tester), greaterThan(0));
    });

    testWidgets('opening a category from the list does not scroll', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      // 没有目标项（从分类列表进入）：停在顶部
      expect(scrollOffset(tester), 0);
    });

    testWidgets('a result whose item is not in the tree does nothing', (
      tester,
    ) async {
      // JPEG 质量只在输出格式为 jpeg 时显示（默认是 original），
      // 但它仍在搜索范围内，所以可以被点到。
      await buildSettingsApp(tester);
      await typeQuery(tester, 'jpeg');
      await tester.tap(find.text('JPEG Quality'));
      await tester.pumpAndSettle();

      // 详情照常打开，不报错，也不滚动
      expect(find.text('Remote Path'), findsOneWidget);
      expect(find.byKey(const ValueKey('imageJpegQuality')), findsNothing);
      expect(scrollOffset(tester), 0);
      expect(tester.takeException(), isNull);
    });

    // 裁定 R60：宽屏双栏布局下，点搜索结果除了切换右侧分类，还要滚到对应项。
    testWidgets(
      'on a tablet, tapping a result scrolls the right pane to the item',
      (tester) async {
        await buildSettingsApp(tester, size: const Size(1280, 800));
        await typeQuery(tester, 'pane navigation');

        await tester.tap(find.text('Invert Pane Navigation'));
        await tester.pumpAndSettle();

        // 右侧切到了 Behavior 分类，目标项滚进了可见范围
        expect(find.text('Invert Pane Navigation'), findsOneWidget);
        final item = find.byKey(const ValueKey('invertPaneNavigation'));
        expect(item, findsOneWidget);
        expectInsideScrollArea(tester, item);
        expect(scrollOffset(tester), greaterThan(0));
      },
    );
  });
}
