// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/widgets/dialogs/theme_dialog.dart';

void main() {
  group('ThemeDialog', () {
    Future<void> pumpDialog(WidgetTester tester, String themeMode) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ThemeDialog(themeMode: themeMode)),
        ),
      );
    }

    testWidgets('displays system, dark, and light options', (tester) async {
      await pumpDialog(tester, 'dark');

      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);
      expect(find.text('Light'), findsOneWidget);
    });

    for (final mode in ['system', 'dark', 'light']) {
      testWidgets('$mode mode is selected when themeMode is $mode', (
        tester,
      ) async {
        await pumpDialog(tester, mode);

        final radio = find.byWidgetPredicate(
          (widget) =>
              widget is RadioListTile<String> &&
              widget.value == mode &&
              widget.groupValue == mode,
        );
        expect(radio, findsOneWidget);
      });
    }

    Future<String?> openAndTap(
      WidgetTester tester,
      String option, {
      String initialMode = 'dark',
    }) async {
      String? selectedTheme;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selectedTheme = await showDialog<String>(
                    context: context,
                    builder: (context) => ThemeDialog(themeMode: initialMode),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
      return selectedTheme;
    }

    testWidgets('selecting System returns system', (tester) async {
      expect(await openAndTap(tester, 'System'), 'system');
    });

    testWidgets('selecting Light returns light', (tester) async {
      expect(await openAndTap(tester, 'Light'), 'light');
    });

    testWidgets('selecting Dark returns dark', (tester) async {
      expect(await openAndTap(tester, 'Dark', initialMode: 'light'), 'dark');
    });

    testWidgets('cancel returns null', (tester) async {
      String? selectedTheme = 'dark';

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selectedTheme = await showDialog<String>(
                    context: context,
                    builder: (context) => const ThemeDialog(themeMode: 'dark'),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(selectedTheme, isNull);
    });
  });
}
