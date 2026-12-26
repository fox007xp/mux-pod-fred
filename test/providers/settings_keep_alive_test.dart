// SSH keep-alive 全局设置（S7）的验证测试。
//
// - AppSettings.keepAliveTimeoutSeconds 的默认值（null = 自动）与
//   copyWith（设置值 / 通过 clearKeepAliveTimeout 清除）。
// - SettingsPersistence 通过 settings_keep_alive_timeout 键的
//   持久化（未保存为 null 自动、保存后恢复往返、非法值回退 null）。
// - SettingsNotifier.setKeepAliveTimeoutSeconds 的状态更新及
//   写入 SharedPreferences / 删除键。
// - ConnectionSection 的 SSH 分组与 keep_alive_timeout_picker 选择后
//   持久化到 SharedPreferences 并能恢复（plan §L4 测试 12）。
//
// 沿用现有 settings 测试（settings_provider_test.dart / settings_persistence_test.dart）的写法。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_persistence.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/sections/connection_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 将 SettingsNotifier.build() 中的 SystemChrome.setPreferredOrientations
    // 变为空操作（与现有 settings 测试相同的处理）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('AppSettings.keepAliveTimeoutSeconds（状态模型）', () {
    test('默认值为 null（自动）', () {
      expect(const AppSettings().keepAliveTimeoutSeconds, isNull);
    });

    test('copyWith 可以设置数值', () {
      final updated = const AppSettings().copyWith(keepAliveTimeoutSeconds: 30);
      expect(updated.keepAliveTimeoutSeconds, 30);
    });

    test('clearKeepAliveTimeout 可以恢复为 null（自动）', () {
      final updated = const AppSettings()
          .copyWith(keepAliveTimeoutSeconds: 30)
          .copyWith(clearKeepAliveTimeout: true);
      expect(updated.keepAliveTimeoutSeconds, isNull);
    });

    test('copyWith 传 null 时保留原值（?? 模式）', () {
      final updated = const AppSettings()
          .copyWith(keepAliveTimeoutSeconds: 30)
          .copyWith();
      expect(updated.keepAliveTimeoutSeconds, 30);
    });

    test('keepAliveTimeoutPresets 即选择器的选项（5/10/15/20/30/60 秒）', () {
      expect(keepAliveTimeoutPresets, [5, 10, 15, 20, 30, 60]);
    });

    group('keepAliveTimeoutFromPersisted（非法值回退为 null）', () {
      test('预设范围内的值原样恢复', () {
        for (final preset in keepAliveTimeoutPresets) {
          expect(AppSettings.keepAliveTimeoutFromPersisted(preset), preset);
        }
      });

      test('预设范围外的 int 回退为 null', () {
        expect(AppSettings.keepAliveTimeoutFromPersisted(4), isNull);
        expect(AppSettings.keepAliveTimeoutFromPersisted(61), isNull);
        expect(AppSettings.keepAliveTimeoutFromPersisted(999), isNull);
      });

      test('类型不符或 null 回退为 null', () {
        expect(AppSettings.keepAliveTimeoutFromPersisted('30'), isNull);
        expect(AppSettings.keepAliveTimeoutFromPersisted(30.0), isNull);
        expect(AppSettings.keepAliveTimeoutFromPersisted(null), isNull);
      });
    });
  });

  group('SettingsPersistence keepAliveTimeout（持久化）', () {
    test('键名为 settings_keep_alive_timeout', () {
      expect(
        SettingsPersistence.keepAliveTimeoutKey,
        'settings_keep_alive_timeout',
      );
    });

    test('未保存时恢复值为 null（自动）', () async {
      final loaded = await SettingsPersistence().load();
      expect(loaded.keepAliveTimeoutSeconds, isNull);
    });

    test('支持保存后再读取恢复', () async {
      final persistence = SettingsPersistence();
      await persistence.save(SettingsPersistence.keepAliveTimeoutKey, 30);
      final loaded = await persistence.load();
      expect(loaded.keepAliveTimeoutSeconds, 30);
    });

    test('保存的非预设值回退为 null（自动）', () async {
      SharedPreferences.setMockInitialValues({
        SettingsPersistence.keepAliveTimeoutKey: 999,
      });
      final loaded = await SettingsPersistence().load();
      expect(loaded.keepAliveTimeoutSeconds, isNull);
    });

    test('保存的类型不符的值回退为 null（自动）', () async {
      SharedPreferences.setMockInitialValues({
        SettingsPersistence.keepAliveTimeoutKey: 'invalid',
      });
      final loaded = await SettingsPersistence().load();
      expect(loaded.keepAliveTimeoutSeconds, isNull);
    });

    test('save(null) 会删除对应键', () async {
      final persistence = SettingsPersistence();
      await persistence.save(SettingsPersistence.keepAliveTimeoutKey, 20);
      await persistence.save(SettingsPersistence.keepAliveTimeoutKey, null);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get(SettingsPersistence.keepAliveTimeoutKey), isNull);
      final loaded = await persistence.load();
      expect(loaded.keepAliveTimeoutSeconds, isNull);
    });
  });

  group('SettingsNotifier.setKeepAliveTimeoutSeconds', () {
    Future<ProviderContainer> pumpContainer(WidgetTester tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SizedBox())),
        ),
      );
      // 通过 read 触发 build()，并用 pumpAndSettle 确保异步 fire-and-forget 的
      // _loadSettings 确实执行完成。
      container.read(settingsProvider);
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('设置的数值会反映到状态与 SharedPreferences', (tester) async {
      final container = await pumpContainer(tester);

      await container
          .read(settingsProvider.notifier)
          .setKeepAliveTimeoutSeconds(20);
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).keepAliveTimeoutSeconds, 20);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(SettingsPersistence.keepAliveTimeoutKey), 20);
    });

    testWidgets('设为 null 恢复自动后，状态为 null 且键被删除', (tester) async {
      final container = await pumpContainer(tester);

      await container
          .read(settingsProvider.notifier)
          .setKeepAliveTimeoutSeconds(20);
      await container
          .read(settingsProvider.notifier)
          .setKeepAliveTimeoutSeconds(null);
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).keepAliveTimeoutSeconds, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get(SettingsPersistence.keepAliveTimeoutKey), isNull);
    });

    testWidgets('持久化后的值在新的容器（相当于重启 App）中恢复', (tester) async {
      final container = await pumpContainer(tester);
      await container
          .read(settingsProvider.notifier)
          .setKeepAliveTimeoutSeconds(15);
      await tester.pumpAndSettle();
      container.dispose();

      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      restarted.read(settingsProvider);
      await tester.pumpAndSettle();

      expect(restarted.read(settingsProvider).keepAliveTimeoutSeconds, 15);
    });
  });

  group('ConnectionSection SSH 分组与选择器（测试 12）', () {
    Future<ProviderContainer> pumpSection(WidgetTester tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const Scaffold(
              body: SingleChildScrollView(child: ConnectionSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('默认（未设置）时显示「自动」', (tester) async {
      await pumpSection(tester);

      expect(find.text('SSH keepalive probe timeout'), findsOneWidget);
      expect(find.text('Auto'), findsOneWidget);
    });

    testWidgets('在选择器中选 10 秒后会持久化到状态与 SharedPreferences', (tester) async {
      final container = await pumpSection(tester);

      final tile = find.text('SSH keepalive probe timeout');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      // 列出「自动」加 6 个预设值选项。
      expect(find.byType(RadioListTile<int>), findsNWidgets(7));

      await tester.tap(find.text('10 s'));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).keepAliveTimeoutSeconds, 10);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(SettingsPersistence.keepAliveTimeoutKey), 10);
      // 对话框关闭，副标题更新为所选值。
      expect(find.text('10 s'), findsOneWidget);
    });

    testWidgets('从已设置值改回「自动」后键会被删除', (tester) async {
      final container = await pumpSection(tester);
      await container
          .read(settingsProvider.notifier)
          .setKeepAliveTimeoutSeconds(20);
      await tester.pumpAndSettle();

      final tile = find.text('SSH keepalive probe timeout');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto'));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).keepAliveTimeoutSeconds, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get(SettingsPersistence.keepAliveTimeoutKey), isNull);
      expect(find.text('Auto'), findsOneWidget);
    });
  });
}
