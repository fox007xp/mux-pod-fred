import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_helpers.dart';

void main() {
  group('Connection category', () {
    testWidgets('lists the SSH group before the Image Transfer group', (
      tester,
    ) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      // R40：SSH 分组（连同后台连接）排在图片传输之前
      expect(
        tester.getTopLeft(find.text('SSH')).dy,
        lessThan(tester.getTopLeft(find.text('Image Transfer')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Background connection')).dy,
        lessThan(tester.getTopLeft(find.text('Image Transfer')).dy),
      );
    });

    testWidgets('displays Image Transfer settings', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      // グループ見出し（toUpperCase 廃止後の新 l10n 文言）
      await scrollUntilFound(tester, find.text('Image Transfer'));
      expect(find.text('Image Transfer'), findsOneWidget);

      await scrollUntilFound(tester, find.text('Remote Path'));
      expect(find.text('Remote Path'), findsOneWidget);

      await scrollUntilFound(tester, find.text('Output Format'));
      expect(find.text('Output Format'), findsOneWidget);

      await scrollUntilFound(tester, find.text('Path Format'));
      expect(find.text('Path Format'), findsOneWidget);

      await scrollUntilFound(tester, find.text('Auto Enter'));
      expect(find.text('Auto Enter'), findsOneWidget);

      await scrollUntilFound(tester, find.text('Bracketed Paste'));
      expect(find.text('Bracketed Paste'), findsOneWidget);
    });

    testWidgets(
      'Clear SSH Host Keys clears stored fingerprints after confirm',
      (tester) async {
        SecureStorageService.setTestValues({
          'hostkey_192.168.1.3_22_ssh-ed25519': 'aa:bb:cc',
          'password_conn1': 'secret',
        });
        addTearDown(() => SecureStorageService.setTestValues(null));

        await buildSettingsApp(tester);
        await openCategory(tester, 'Connection & Transfer');

        await scrollUntilFound(tester, find.text('Clear SSH Host Keys'));
        await tester.tap(find.text('Clear SSH Host Keys'));
        await tester.pumpAndSettle();

        // 確認ダイアログ
        expect(find.text('Clear SSH host keys?'), findsOneWidget);

        await tester.tap(find.text('Clear'));
        await tester.pumpAndSettle();

        final service = SecureStorageService();
        expect(
          await service.getHostKeyFingerprint('192.168.1.3', 22, 'ssh-ed25519'),
          isNull,
        );
        // 認証情報は残る
        expect(await service.getPassword('conn1'), 'secret');
        expect(find.text('SSH host keys cleared'), findsOneWidget);
      },
    );

    testWidgets('Clear SSH Host Keys cancel keeps fingerprints', (
      tester,
    ) async {
      SecureStorageService.setTestValues({
        'hostkey_192.168.1.3_22_ssh-ed25519': 'aa:bb:cc',
      });
      addTearDown(() => SecureStorageService.setTestValues(null));

      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      await scrollUntilFound(tester, find.text('Clear SSH Host Keys'));
      await tester.tap(find.text('Clear SSH Host Keys'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(
        await SecureStorageService().getHostKeyFingerprint(
          '192.168.1.3',
          22,
          'ssh-ed25519',
        ),
        'aa:bb:cc',
      );
    });

    testWidgets('parallel uploads dialog passes the 1-8 range', (tester) async {
      // setter 会写 SharedPreferences，先 mock 掉
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      await scrollUntilFound(tester, find.text('Parallel uploads'));
      await tester.tap(find.text('Parallel uploads'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '99',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Save'),
        ),
      );
      await tester.pumpAndSettle();

      // 超出范围：对话框不关闭并提示范围，按上限保存
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Allowed range is 1 to 8. Saved as 8.'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AlertDialog)),
      );
      expect(container.read(settingsProvider).uploadConcurrency, 8);
    });

    testWidgets('upload chunk size dialog passes the 16-8192 range', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      await scrollUntilFound(tester, find.text('Upload chunk size (KB)'));
      await tester.tap(find.text('Upload chunk size (KB)'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '4',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Save'),
        ),
      );
      await tester.pumpAndSettle();

      // 低于下限：对话框不关闭并提示范围，按下限保存
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('Allowed range is 16 to 8192. Saved as 16.'),
        findsOneWidget,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AlertDialog)),
      );
      expect(container.read(settingsProvider).uploadChunkKb, 16);
    });

    testWidgets('传图片前确认开关在图片传输分组里，默认开', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      final tile = find.byKey(const ValueKey('imageSkipConfirm'));
      await scrollUntilFound(tester, tile);
      expect(find.text('Ask before sending images'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      // 位于"图片传输"分组标题之下
      expect(
        tester.getTopLeft(find.text('Image Transfer')).dy,
        lessThan(tester.getTopLeft(tile).dy),
      );
    });

    testWidgets('传图片前确认：关掉写入 imageSkipConfirm=true，打开写回 false', (tester) async {
      // setter 会写 SharedPreferences，先 mock 掉
      SharedPreferences.setMockInitialValues({});
      await buildSettingsApp(tester);
      await openCategory(tester, 'Connection & Transfer');

      await scrollUntilFound(tester, find.text('Ask before sending images'));
      final container = ProviderScope.containerOf(
        tester.element(find.text('Ask before sending images')),
      );

      // 关掉：之后传图片不再弹确认框
      await tester.tap(find.text('Ask before sending images'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).imageSkipConfirm, isTrue);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('imageSkipConfirm')),
            )
            .value,
        isFalse,
      );

      // 重新打开：恢复弹确认框
      await tester.tap(find.text('Ask before sending images'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).imageSkipConfirm, isFalse);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('imageSkipConfirm')),
            )
            .value,
        isTrue,
      );
    });
  });
}
