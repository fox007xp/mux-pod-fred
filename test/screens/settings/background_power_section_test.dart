import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/sections/background_power_section.dart';
import '../../helpers/fake_settings_notifier.dart';

void main() {
  testWidgets('three network settings can independently change modes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => FakeSettingsNotifier(settings: const AppSettings()),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(child: BackgroundPowerSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final network in NetworkKind.values) {
      final tile = find.byKey(ValueKey('background-${network.name}'));
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mode-connection')));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BackgroundPowerSection)),
      );
      expect(
        container.read(settingsProvider).backgroundModeFor(network),
        BackgroundMode.connection,
      );
    }
  });

  testWidgets(
    'Android shows open-system-settings button that invokes channel',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        SharedPreferences.setMockInitialValues({});
        final methods = <String>[];
        const channel = MethodChannel('com.muxpod.app/app_settings');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          methods.add(call.method);
          return true;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsProvider.overrideWith(
                () => FakeSettingsNotifier(settings: const AppSettings()),
              ),
            ],
            child: const MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: SingleChildScrollView(child: BackgroundPowerSection()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final button = find.byKey(const ValueKey('openSystemAppSettings'));
        expect(button, findsOneWidget);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();

        expect(methods, ['openAppSettings']);
        messenger.setMockMethodCallHandler(channel, null);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('non-Android hides open-system-settings button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              () => FakeSettingsNotifier(settings: const AppSettings()),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(child: BackgroundPowerSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('openSystemAppSettings')), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
