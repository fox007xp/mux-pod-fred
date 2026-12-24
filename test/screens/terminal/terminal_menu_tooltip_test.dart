import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';

import '../../helpers/terminal_test_scaffold.dart';

void main() {
  testWidgets('终端右上角菜单按钮带 tooltip 且点击打开终端菜单', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(tester);

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.byTooltip(l10n.termTerminalOptions), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.termTerminalOptions));
    await tester.pumpAndSettle();
    expect(find.text(l10n.termTerminalOptions), findsWidgets);
  });
}
