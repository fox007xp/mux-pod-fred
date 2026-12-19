import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/home/widgets/home_bottom_nav_bar.dart';

void main() {
  Future<void> pumpNavBar(WidgetTester tester, Locale locale) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          bottomNavigationBar: HomeBottomNavBar(
            currentTab: 2,
            onSelectTab: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('底栏的告警标签与页面标题用词一致', (tester) async {
    // 各语言的旧标签（通知 / Notify）不应再出现
    const labels = {
      'en': ('Alerts', 'Notify'),
      'ja': ('アラート', '通知'),
      'zh': ('告警', '通知'),
    };

    for (final entry in labels.entries) {
      await pumpNavBar(tester, Locale(entry.key));
      expect(
        find.text(entry.value.$1),
        findsOneWidget,
        reason: '${entry.key} 底栏应显示新标签',
      );
      expect(
        find.text(entry.value.$2),
        findsNothing,
        reason: '${entry.key} 底栏不应再显示旧标签',
      );
    }
  });
}
