import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/main.dart' show resolveAppThemeMode;
import 'package:flutter_muxpod/providers/settings_persistence.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/sections/display_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('themeMode persistence & notifier', () {
    test(
      'legacy darkMode=true migrates to themeMode dark when new key absent',
      () async {
        SharedPreferences.setMockInitialValues({'settings_dark_mode': true});
        final settings = await SettingsPersistence().load();
        expect(settings.themeMode, 'dark');
        expect(settings.darkMode, isTrue);
      },
    );

    test(
      'legacy darkMode=false migrates to themeMode light when new key absent',
      () async {
        SharedPreferences.setMockInitialValues({'settings_dark_mode': false});
        final settings = await SettingsPersistence().load();
        expect(settings.themeMode, 'light');
        expect(settings.darkMode, isFalse);
      },
    );

    test('fresh install defaults to dark themeMode', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsPersistence().load();
      expect(settings.themeMode, 'dark');
    });

    test('saved system themeMode wins over legacy darkMode bool', () async {
      SharedPreferences.setMockInitialValues({
        'settings_theme_mode': 'system',
        'settings_dark_mode': false,
      });
      final settings = await SettingsPersistence().load();
      expect(settings.themeMode, 'system');
    });

    test(
      'invalid saved themeMode falls back to legacy darkMode bool',
      () async {
        SharedPreferences.setMockInitialValues({
          'settings_theme_mode': 'neon',
          'settings_dark_mode': false,
        });
        final settings = await SettingsPersistence().load();
        expect(settings.themeMode, 'light');
      },
    );

    testWidgets(
      'setThemeMode persists system and setDarkMode syncs themeMode',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              SystemChannels.platform,
              (_) async => null,
            );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });
        final container = ProviderContainer();
        addTearDown(container.dispose);

        container.read(settingsProvider);
        await tester.pumpAndSettle();

        await container.read(settingsProvider.notifier).setThemeMode('system');
        var prefs = await SharedPreferences.getInstance();
        expect(container.read(settingsProvider).themeMode, 'system');
        expect(prefs.getString('settings_theme_mode'), 'system');

        // 重载后仍能恢复 system
        final reloaded = await SettingsPersistence().load();
        expect(reloaded.themeMode, 'system');

        await container.read(settingsProvider.notifier).setThemeMode('light');
        prefs = await SharedPreferences.getInstance();
        expect(container.read(settingsProvider).darkMode, isFalse);
        expect(prefs.getBool('settings_dark_mode'), isFalse);

        // 旧 setter 兼容同步 themeMode
        await container.read(settingsProvider.notifier).setDarkMode(true);
        expect(container.read(settingsProvider).themeMode, 'dark');
      },
    );
  });

  group('themeMode UI & platform brightness', () {
    test('resolveAppThemeMode maps strings to Flutter ThemeMode', () {
      expect(resolveAppThemeMode('system'), ThemeMode.system);
      expect(resolveAppThemeMode('dark'), ThemeMode.dark);
      expect(resolveAppThemeMode('light'), ThemeMode.light);
      expect(resolveAppThemeMode('unknown'), ThemeMode.dark);
    });

    testWidgets('system mode follows platform brightness changes', (
      tester,
    ) async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(binding.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: resolveAppThemeMode('system'),
          home: Builder(
            builder: (context) => Text(
              Theme.of(context).brightness == Brightness.dark
                  ? 'CURRENT_DARK'
                  : 'CURRENT_LIGHT',
            ),
          ),
        ),
      );
      expect(find.text('CURRENT_LIGHT'), findsOneWidget);

      binding.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(find.text('CURRENT_DARK'), findsOneWidget);
    });

    testWidgets('DisplaySection theme tile shows System and updates settings', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'settings_dark_mode': true});
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: DisplaySection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('theme')),
          matching: find.text('Dark'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('theme')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('theme')),
          matching: find.text('System'),
        ),
        findsOneWidget,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DisplaySection)),
      );
      expect(container.read(settingsProvider).themeMode, 'system');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings_theme_mode'), 'system');
    });
  });
}
