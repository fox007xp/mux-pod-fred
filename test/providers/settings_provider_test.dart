// 验证 settings_provider 持久化与状态管理的测试。
//
// - scrollSendInput / invertScrollSendDirection（Scroll Send 设置）的
//   持久化、copyWith 验证（源自 scroll-emulation）。
// - 确认 SettingsNotifier.setLanguage() 会写入 SharedPreferences 的 'settings_language'
//   键，并在新容器（相当于应用重启）重新读取（reload() /
//   build() 内的 _loadSettings）后被恢复。
//
// 注意: SettingsNotifier.build()/_loadSettings() 会
// 调用 SystemChrome.setPreferredOrientations，因此测试中
// 把 SystemChannels.platform mock 成 no-op。
// （_applyRefreshRate 受 Platform.isAndroid 守卫限制，在测试宿主上
// 不会执行。）
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _languageKey = 'settings_language';

/// SettingsNotifier.build() 会以 fire-and-forget 方式启动 _loadSettings()，
/// 因此在裸 ProviderContainer 测试中，无法保证 dispose 之前异步流程已完成。
/// 用 testWidgets + pumpAndSettle 确保完成后再验证。
// inventory: TEST-SETTINGS-PROVIDER-001
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 把 _loadSettings() 内的 SystemChrome.setPreferredOrientations 变成 no-op
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    // 重置 l10n 语言缓存，避免影响其他测试。
    setCachedLanguage(null);
  });

  group('AppSettings scrollSendInput / invertScrollSendDirection', () {
    Future<ProviderContainer> pumpContainer(WidgetTester tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SizedBox())),
        ),
      );
      // 先用 read 触发 build()，再用 pumpAndSettle 确保 fire-and-forget 的 _loadSettings
      // 完成（read 是同步返回默认值，
      // 所以紧接着的 read 会返回更新后的 state）
      container.read(settingsProvider);
      await tester.pumpAndSettle();
      return container;
    }

    // inventory: TEST-SETTINGS-PROVIDER-002
    testWidgets('defaults are wheel and false', (tester) async {
      final container = await pumpContainer(tester);

      final settings = container.read(settingsProvider);
      expect(settings.scrollSendInput, 'wheel');
      expect(settings.invertScrollSendDirection, isFalse);
    });

    // inventory: TEST-SETTINGS-PROVIDER-003
    testWidgets('loads persisted values from prefs', (tester) async {
      SharedPreferences.setMockInitialValues({
        'settings_scroll_send_input': 'key',
        'settings_invert_scroll_send_direction': true,
      });
      final container = await pumpContainer(tester);

      final settings = container.read(settingsProvider);
      expect(settings.scrollSendInput, 'key');
      expect(settings.invertScrollSendDirection, isTrue);
    });

    // inventory: TEST-SETTINGS-PROVIDER-004
    testWidgets('setScrollSendInput updates state and persists', (
      tester,
    ) async {
      final container = await pumpContainer(tester);

      await container.read(settingsProvider.notifier).setScrollSendInput('key');
      await tester.pump();

      final settings = container.read(settingsProvider);
      expect(settings.scrollSendInput, 'key');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings_scroll_send_input'), 'key');
    });

    // inventory: TEST-SETTINGS-PROVIDER-005
    testWidgets('setInvertScrollSendDirection updates state and persists', (
      tester,
    ) async {
      final container = await pumpContainer(tester);

      await container
          .read(settingsProvider.notifier)
          .setInvertScrollSendDirection(true);
      await tester.pump();

      final settings = container.read(settingsProvider);
      expect(settings.invertScrollSendDirection, isTrue);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_invert_scroll_send_direction'), isTrue);
    });

    // inventory: TEST-SETTINGS-PROVIDER-006
    test('copyWith preserves other settings', () {
      const base = AppSettings();
      final updated = base.copyWith(
        scrollSendInput: 'key',
        invertScrollSendDirection: true,
        autoFitZoomOnScrollSend: true,
      );
      expect(updated.scrollSendInput, 'key');
      expect(updated.invertScrollSendDirection, isTrue);
      expect(updated.autoFitZoomOnScrollSend, isTrue);
      expect(updated.invertPaneNavigation, isFalse);
      expect(updated.darkMode, isTrue);
    });

    // inventory: TEST-SETTINGS-PROVIDER-008
    testWidgets('autoFitZoomOnScrollSend defaults to false', (tester) async {
      final container = await pumpContainer(tester);
      expect(container.read(settingsProvider).autoFitZoomOnScrollSend, isFalse);
    });

    // inventory: TEST-SETTINGS-PROVIDER-009
    testWidgets('setAutoFitZoomOnScrollSend updates state and persists', (
      tester,
    ) async {
      final container = await pumpContainer(tester);

      await container
          .read(settingsProvider.notifier)
          .setAutoFitZoomOnScrollSend(true);
      await tester.pump();

      expect(container.read(settingsProvider).autoFitZoomOnScrollSend, isTrue);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_auto_fit_zoom_on_scroll_send'), isTrue);
    });
  });

  group('wheelSendVerifiedProvider', () {
    // inventory: TEST-SETTINGS-PROVIDER-007
    test('defaults to true (verified via Phase 0 B1/B2)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(wheelSendVerifiedProvider), isTrue);
    });
  });

  group('SettingsNotifier language 持久化', () {
    test('未保存时默认为 "system"', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).language, 'system');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(_languageKey), isFalse);
    });

    test('setLanguage 会更新 state 并保存到 SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // 等 build() 内 fire-and-forget 的 _loadSettings 完成后再修改
      // （还在 pending 时修改 state，riverpod 会抛错）
      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setLanguage('zh');

      expect(container.read(settingsProvider).language, 'zh');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_languageKey), 'zh');
    });

    test('保存的语言在新容器（相当于重启）重新读取后被恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setLanguage('zh');

      // 模拟应用重启: 用新的 ProviderContainer 重新读取
      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(settingsProvider.notifier).reload();

      expect(restarted.read(settingsProvider).language, 'zh');
    });

    test('"en" 与 "system" 也能通过往返被恢复', () async {
      for (final language in ['en', 'system']) {
        SharedPreferences.setMockInitialValues({});

        final container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(settingsProvider.notifier).reload();
        await container.read(settingsProvider.notifier).setLanguage(language);
        expect(container.read(settingsProvider).language, language);

        final restarted = ProviderContainer();
        addTearDown(restarted.dispose);
        await restarted.read(settingsProvider.notifier).reload();

        expect(
          restarted.read(settingsProvider).language,
          language,
          reason: 'language="$language" 在重新读取后仍被保留',
        );
      }
    });

    test('reload() 会重新应用 SharedPreferences 中保存的值', () async {
      // 事先已有保存值的状态（相当于应用刚重启）
      SharedPreferences.setMockInitialValues({_languageKey: 'en'});

      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).language, 'en');

      // 改写保存值后 reload() → 被反映
      await container.read(settingsProvider.notifier).setLanguage('system');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_languageKey, 'ja');
      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).language, 'zh');
    });
  });

  group('SettingsNotifier cjkMode 持久化', () {
    test('未保存时默认为 false', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).cjkMode, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('settings_cjk_mode'), isFalse);
    });

    test('setCjkMode 会更新 state 并保存到 SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setCjkMode(true);

      expect(container.read(settingsProvider).cjkMode, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_cjk_mode'), isTrue);
    });

    test('保存的 cjkMode 在新容器（相当于重启）重新读取后被恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setCjkMode(true);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(settingsProvider.notifier).reload();

      expect(restarted.read(settingsProvider).cjkMode, isTrue);
    });

    test('copyWith 未指定 cjkMode 时只修改其他设置', () {
      const base = AppSettings(cjkMode: true);
      final updated = base.copyWith(keepScreenOn: false);
      expect(updated.cjkMode, isTrue);
      expect(updated.keepScreenOn, isFalse);

      final toggled = base.copyWith(cjkMode: false);
      expect(toggled.cjkMode, isFalse);
    });
  });

  group('传图片前确认（imageSkipConfirm）持久化', () {
    test('未保存时默认关闭', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).imageSkipConfirm, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('settings_image_skip_confirm'), isFalse);
    });

    test('setImageSkipConfirm 更新 state 并写入 SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setImageSkipConfirm(true);

      expect(container.read(settingsProvider).imageSkipConfirm, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_image_skip_confirm'), isTrue);
    });

    test('保存的值在新的容器（相当于重启）里重新读取后恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).reload();
      await container.read(settingsProvider.notifier).setImageSkipConfirm(true);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(settingsProvider.notifier).reload();

      expect(restarted.read(settingsProvider).imageSkipConfirm, isTrue);
    });

    test('copyWith 不指定 imageSkipConfirm 时保留原值', () {
      const base = AppSettings(imageSkipConfirm: true);
      final updated = base.copyWith(keepScreenOn: false);
      expect(updated.imageSkipConfirm, isTrue);
      expect(updated.keepScreenOn, isFalse);

      final toggled = base.copyWith(imageSkipConfirm: false);
      expect(toggled.imageSkipConfirm, isFalse);
    });
  });

  group('SettingsNotifier keepKeyboardOnEnter 持久化', () {
    test('未保存时默认为 true', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(container.read(settingsProvider).keepKeyboardOnEnter, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('settings_keep_keyboard_on_enter'), isFalse);
    });

    test('setKeepKeyboardOnEnter 会更新 state 并保存到 SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();
      await container
          .read(settingsProvider.notifier)
          .setKeepKeyboardOnEnter(true);

      expect(container.read(settingsProvider).keepKeyboardOnEnter, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('settings_keep_keyboard_on_enter'), isTrue);
    });

    test('保存的 keepKeyboardOnEnter 在新容器（相当于重启）重新读取后被恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).reload();
      await container
          .read(settingsProvider.notifier)
          .setKeepKeyboardOnEnter(true);

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      await restarted.read(settingsProvider.notifier).reload();

      expect(restarted.read(settingsProvider).keepKeyboardOnEnter, isTrue);
    });

    test('copyWith 未指定 keepKeyboardOnEnter 时只修改其他设置', () {
      const base = AppSettings(keepKeyboardOnEnter: true);
      final updated = base.copyWith(keepScreenOn: false);
      expect(updated.keepKeyboardOnEnter, isTrue);
      expect(updated.keepScreenOn, isFalse);

      final toggled = base.copyWith(keepKeyboardOnEnter: false);
      expect(toggled.keepKeyboardOnEnter, isFalse);
    });
  });

  group('SettingsNotifier experimentalHerdrCaretPositionEnabled 持久化', () {
    test('未保存时默认为 false', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(
        container.read(settingsProvider).experimentalHerdrCaretPositionEnabled,
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.containsKey('settings_experimental_herdr_caret_position_enabled'),
        isFalse,
      );
    });

    test(
      'setExperimentalHerdrCaretPositionEnabled 会更新 state 并保存到 SharedPreferences',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await container.read(settingsProvider.notifier).reload();
        await container
            .read(settingsProvider.notifier)
            .setExperimentalHerdrCaretPositionEnabled(true);

        expect(
          container
              .read(settingsProvider)
              .experimentalHerdrCaretPositionEnabled,
          isTrue,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getBool('settings_experimental_herdr_caret_position_enabled'),
          isTrue,
        );
      },
    );

    test(
      '保存的 experimentalHerdrCaretPositionEnabled 在新容器（相当于重启）重新读取后被恢复',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(settingsProvider.notifier).reload();
        await container
            .read(settingsProvider.notifier)
            .setExperimentalHerdrCaretPositionEnabled(true);

        final restarted = ProviderContainer();
        addTearDown(restarted.dispose);
        await restarted.read(settingsProvider.notifier).reload();

        expect(
          restarted
              .read(settingsProvider)
              .experimentalHerdrCaretPositionEnabled,
          isTrue,
        );
      },
    );

    test('copyWith 未指定 experimentalHerdrCaretPositionEnabled 时只修改其他设置', () {
      const base = AppSettings(experimentalHerdrCaretPositionEnabled: true);
      final updated = base.copyWith(keepScreenOn: false);
      expect(updated.experimentalHerdrCaretPositionEnabled, isTrue);
      expect(updated.keepScreenOn, isFalse);

      final toggled = base.copyWith(
        experimentalHerdrCaretPositionEnabled: false,
      );
      expect(toggled.experimentalHerdrCaretPositionEnabled, isFalse);
    });
  });

  group('SettingsNotifier experimentalHerdrHyperlinksEnabled 持久化', () {
    test('未保存时默认为 false', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(settingsProvider.notifier).reload();

      expect(
        container.read(settingsProvider).experimentalHerdrHyperlinksEnabled,
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.containsKey('settings_experimental_herdr_hyperlinks_enabled'),
        isFalse,
      );
    });

    test(
      'setExperimentalHerdrHyperlinksEnabled 会更新 state 并保存到 SharedPreferences',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await container.read(settingsProvider.notifier).reload();
        await container
            .read(settingsProvider.notifier)
            .setExperimentalHerdrHyperlinksEnabled(true);

        expect(
          container.read(settingsProvider).experimentalHerdrHyperlinksEnabled,
          isTrue,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getBool('settings_experimental_herdr_hyperlinks_enabled'),
          isTrue,
        );
      },
    );

    test(
      '保存的 experimentalHerdrHyperlinksEnabled 在新容器（相当于重启）重新读取后被恢复',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(settingsProvider.notifier).reload();
        await container
            .read(settingsProvider.notifier)
            .setExperimentalHerdrHyperlinksEnabled(true);

        final restarted = ProviderContainer();
        addTearDown(restarted.dispose);
        await restarted.read(settingsProvider.notifier).reload();

        expect(
          restarted.read(settingsProvider).experimentalHerdrHyperlinksEnabled,
          isTrue,
        );
      },
    );

    test('copyWith 未指定 experimentalHerdrHyperlinksEnabled 时只修改其他设置', () {
      const base = AppSettings(experimentalHerdrHyperlinksEnabled: true);
      final updated = base.copyWith(keepScreenOn: false);
      expect(updated.experimentalHerdrHyperlinksEnabled, isTrue);
      expect(updated.keepScreenOn, isFalse);

      final toggled = base.copyWith(experimentalHerdrHyperlinksEnabled: false);
      expect(toggled.experimentalHerdrHyperlinksEnabled, isFalse);
    });
  });
}
