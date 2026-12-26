// 设置搜索 UI（settings_search_field / settings_search_results_view）的测试。
//
// 计划 §L3 P2-C8 的验证项:
// - 字段显示（hint）
// - 输入→筛选（en）、zh locale + '字体'
// - 分组标题（分类名）
// - 空结果 + 清除
// - 点击结果 → push（手机、保留查询）
// - 平板（1280×800、dpr 1.0）→ 选择分类 + 清除查询
// - `testTextInput.isVisible == false` 键盘不显示（autofocus 关闭）
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/screens/settings/widgets/settings_section_header.dart';
import 'package:flutter_muxpod/screens/settings/widgets/settings_search_field.dart';

import 'test_helpers.dart';

void main() {
  Future<void> typeQuery(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
  }

  /// 搜索字段当前的输入值（用于验证 Provider→controller 同步）。
  String searchFieldText(WidgetTester tester) {
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(SettingsSearchField),
        matching: find.byType(TextField),
      ),
    );
    return field.controller?.text ?? '';
  }

  group('Settings search field', () {
    testWidgets('shows hint and does not auto-focus keyboard', (tester) async {
      await buildSettingsApp(tester);

      expect(find.text('Search settings…'), findsOneWidget);
      // autofocus 关闭: 键盘（测试输入）不显示
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('clearing via suffix icon restores the category list', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'font');
      expect(find.text('Font Size'), findsOneWidget);
      // 通过清除按钮（suffix icon）回到列表
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();
      expect(find.text('Display'), findsOneWidget);
      expect(find.text('Behavior'), findsOneWidget);
      expect(find.text('Search settings…'), findsOneWidget);
    });
  });

  group('Settings search filtering', () {
    testWidgets('narrows to matching items (en)', (tester) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'font');

      // 搜索结果: 命中 Font Size / Font Family / Minimum Font Size
      expect(find.text('Font Size'), findsOneWidget);
      expect(find.text('Font Family'), findsOneWidget);
      // 分类列表被隐藏
      expect(find.text('Behavior'), findsNothing);
    });

    testWidgets('matches the experimental Herdr caret toggle by title', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'caret');

      expect(find.text('Experimental: Herdr caret position'), findsOneWidget);
    });

    testWidgets('matches Chinese labels from a Chinese locale', (tester) async {
      await buildSettingsApp(tester, locale: const Locale('zh'));
      await typeQuery(tester, '字体');

      // 中文标签匹配：字体大小
      expect(find.text('字体大小'), findsOneWidget);
      // 分组标题 = 分类名「显示」
      expect(find.text('显示'), findsOneWidget);
      // 其它分类（行为）隐藏
      expect(find.text('行为'), findsNothing);
    });

    testWidgets('shows category group headings', (tester) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'font');

      // 分组标题 = 所属分类名（Display）
      expect(find.text('Display'), findsOneWidget);
    });

    testWidgets('shows empty state and restores list after clear', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'zzzzzz');

      expect(find.text('No matching settings'), findsOneWidget);
      expect(find.text('Try a different search term'), findsOneWidget);

      // 通过空状态下的清除按钮回到列表
      await tester.tap(find.widgetWithText(OutlinedButton, 'Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Display'), findsOneWidget);
      expect(find.text('Behavior'), findsOneWidget);
    });
  });

  group('Settings search result tap', () {
    testWidgets('tapping a result pushes the category detail (query kept)', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await typeQuery(tester, 'adjust');

      await tester.tap(find.text('Adjust Mode'));
      await tester.pumpAndSettle();

      // 打开分类详情（Display）
      expect(find.text('Auto Fit'), findsOneWidget);

      // 返回后回到列表且查询被保留（Provider 非 autoDispose）
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Adjust Mode'), findsOneWidget);
      // 字段里还留着查询（用 TextField 的输入值验证）
      expect(searchFieldText(tester), 'adjust');
    });

    testWidgets('tablet: tapping a result selects category and clears query', (
      tester,
    ) async {
      await buildSettingsApp(tester, size: const Size(1280, 800));

      // 平板: 左栏搜索
      await typeQuery(tester, 'adjust');
      // 右栏初始 Display 详情里也有 'Adjust Mode'，
      // 所以点击左栏的搜索结果 tile（树序中靠前的那个）。
      await tester.tap(find.text('Adjust Mode').first);
      await tester.pumpAndSettle();

      // 右栏切到 Display 详情并清除查询
      // （右栏详情里只留 1 处 'Adjust Mode'）
      expect(find.text('Adjust Mode'), findsOneWidget);
      expect(find.text('Auto Fit'), findsOneWidget);
      expect(find.text('Display'), findsWidgets); // 左栏回到列表
      // Provider 的 clear 也会同步到字段（ref.listen 同步）
      expect(searchFieldText(tester), '');
    });
  });

  group('Settings search tablet overflow (T-1 回归)', () {
    testWidgets('broad query does not overflow the tablet left pane', (
      tester,
    ) async {
      final overflowErrors = <FlutterErrorDetails>[];
      final originalOnError = FlutterError.onError;
      // 捕获 RenderFlex overflow 的方式（#T-1 回归）
      FlutterError.onError = (details) {
        if (details.toString().contains('A RenderFlex overflowed')) {
          overflowErrors.add(details);
        } else {
          originalOnError?.call(details);
        }
      };
      addTearDown(() => FlutterError.onError = originalOnError);

      await buildSettingsApp(tester, size: const Size(1280, 800));
      // 能命中 30 条以上的宽泛单字符查询（'e' 在 title/desc 中高频出现）
      await typeQuery(tester, 'e');
      await tester.pumpAndSettle();

      // 左栏可滚动，所以没有 overflow
      expect(overflowErrors, isEmpty);
    });
  });

  group('Settings search semantics (P3-C10)', () {
    testWidgets('search result category headings expose isHeader', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await buildSettingsApp(tester);
      await typeQuery(tester, 'font');

      // 搜索结果的分类分组标题（Display）作为 header 暴露
      final heading = find.descendant(
        of: find.byType(SettingsSectionHeader),
        matching: find.text('Display'),
      );
      expect(tester.getSemantics(heading).flagsCollection.isHeader, isTrue);
      handle.dispose();
    });

    testWidgets('category body heading exposes isHeader', (tester) async {
      final handle = tester.ensureSemantics();
      await buildSettingsApp(tester);
      await openCategory(tester, 'Display');

      // 分类详情开头的分类名标题（Display）
      final heading = find.descendant(
        of: find.byType(SettingsSectionHeader),
        matching: find.text('Display'),
      );
      expect(tester.getSemantics(heading).flagsCollection.isHeader, isTrue);
      handle.dispose();
    });
  });
}
