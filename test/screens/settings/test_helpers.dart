import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/settings/settings_screen.dart';

/// 在测试用界面环境中启动设置页。
///
/// [size] 为逻辑尺寸（devicePixelRatio 1.0），默认 390x844（手机尺寸）。
/// 平板（1280x800）与临界宽度（599 / 600）测试需显式传入 [size]。
/// [locale] 与 [platform] 由需要的测试显式指定。
/// 需要 override provider 的测试（如 wheelSendVerifiedProvider）由于
/// Riverpod 3.x 未公开导出 `Override` 类型，不经过本辅助函数，
/// 改为在测试中直接构造 ProviderScope（沿用既有做法，见 TEST-SETTINGS-UI-004）。
Future<void> buildSettingsApp(
  WidgetTester tester, {
  TargetPlatform? platform,
  Locale? locale,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // 支持覆盖平台，用于验证 CJK 模式开关仅在 iOS 显示
        theme: platform == null ? null : ThemeData(platform: platform),
        locale: locale,
        home: const SettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 在分类列表中点击标题为 [title] 的分类进入详情页。
Future<void> openCategory(WidgetTester tester, String title) async {
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

/// 分类详情页的滚动区域（key 为 `Key('settingsScrollArea')`）。
///
/// 因为搜索输入框（TextField/EditableText）内部自带 Scrollable，
/// 直接用 `find.byType(Scrollable).first` 会定位不准（DR-13）。
/// 该 ListView 的 key 在 P1-C3 中已添加。
final Finder settingsScrollArea = find.byKey(const Key('settingsScrollArea'));

/// 分类详情页内部的 Scrollable（带 key 的 ListView 内部滚动对象）。
final Finder settingsScrollable = find.descendant(
  of: settingsScrollArea,
  matching: find.byType(Scrollable),
);

/// 在分类详情页内滚动直到 [finder] 可见。
///
/// 查找前先把滚动位置拉回顶部，避免上一次 `ensureVisible` 造成的
/// 位置偏差（目标项滚到屏幕上方之外被惰性列表卸载），
/// 使查找结果不受其影响。最后用 `Scrollable.ensureVisible(alignment: 0.5)`
/// 让目标完整显示在屏幕内再返回（惰性列表只是构建出 widget 不代表
/// 它当前一定在可视区域内）。
Future<void> scrollUntilFound(WidgetTester tester, Finder finder) async {
  final position = tester.state<ScrollableState>(settingsScrollable).position;
  if (position.pixels > 0) {
    position.jumpTo(0);
    await tester.pump();
  }
  await tester.scrollUntilVisible(finder, 200, scrollable: settingsScrollable);
  await Scrollable.ensureVisible(
    finder.evaluate().single,
    alignment: 0.5,
    duration: Duration.zero,
  );
  await tester.pump();
}
