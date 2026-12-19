// 表单的私钥下拉：没有密钥时给"去生成密钥"入口；已选密钥被删除时按未选择显示。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_screen.dart';
import 'package:flutter_muxpod/screens/keys/key_generate_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

class _StaticConnectionsNotifier extends ConnectionsNotifier {
  _StaticConnectionsNotifier(this.connections);

  final List<Connection> connections;

  @override
  ConnectionsState build() => ConnectionsState(connections: connections);
}

/// 渲染表单。[keys] 是本地已保存的密钥元数据。
Future<void> _pumpForm(
  WidgetTester tester, {
  Connection? existing,
  List<Map<String, Object?>> keys = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'ssh_keys_meta': jsonEncode(keys)});
  SecureStorageService.setTestValues(const {});
  addTearDown(() => SecureStorageService.setTestValues(null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier([if (existing != null) existing]),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectionFormScreen(connectionId: existing?.id),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, Object?> _keyMeta(String id) => {
  'id': id,
  'name': id,
  'type': 'ed25519',
  'createdAt': '2026-01-01T00:00:00.000',
};

Finder _field(int index) => find.byType(TextFormField).at(index);

String _fieldText(WidgetTester tester, int index) =>
    tester.widget<TextFormField>(_field(index)).controller!.text;

/// 把认证方式切到私钥。
Future<void> _selectPrivateKeyAuth(WidgetTester tester) async {
  await tester.tap(find.text('Private Key'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('no keys: shows the generate-key entry beside the hint', (
    tester,
  ) async {
    await _pumpForm(tester);

    // 密码认证时不显示。
    expect(find.text('Generate a Key'), findsNothing);

    await _selectPrivateKeyAuth(tester);

    expect(
      find.text('No SSH keys found. Add keys in the Keys section.'),
      findsOneWidget,
    );
    expect(find.text('Generate a Key'), findsOneWidget);
  });

  testWidgets('a key exists: no generate-key entry', (tester) async {
    await _pumpForm(tester, keys: [_keyMeta('k1')]);

    await _selectPrivateKeyAuth(tester);

    expect(find.text('Generate a Key'), findsNothing);
    expect(
      find.text('No SSH keys found. Add keys in the Keys section.'),
      findsNothing,
    );
  });

  testWidgets(
    'no keys: the entry opens the generate screen; returning keeps the typed fields',
    (tester) async {
      await _pumpForm(tester);

      await tester.enterText(_field(1), '192.168.1.1');
      await tester.enterText(_field(3), 'user');
      await _selectPrivateKeyAuth(tester);

      await tester.tap(find.text('Generate a Key'));
      await tester.pumpAndSettle();

      // 生成页是 push 上来的，不是替换表单。
      expect(find.byType(KeyGenerateScreen), findsOneWidget);

      // 不生成，直接从生成页返回。
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(find.byType(KeyGenerateScreen), findsNothing);
      expect(find.byType(ConnectionFormScreen), findsOneWidget);
      expect(_fieldText(tester, 1), '192.168.1.1');
      expect(_fieldText(tester, 3), 'user');
    },
  );

  testWidgets(
    'no keys: a key generated from the form is offered in the dropdown',
    (tester) async {
      await _pumpForm(tester);
      await _selectPrivateKeyAuth(tester);

      await tester.tap(find.text('Generate a Key'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byType(KeyGenerateScreen),
          matching: find.byType(TextFormField),
        ),
        'deploy-key',
      );
      await tester.tap(find.text('Generate'));
      await tester.pumpAndSettle();

      // 生成成功后回到表单：新密钥出现在下拉里，"没有密钥"的提示和入口消失。
      expect(find.byType(KeyGenerateScreen), findsNothing);
      expect(find.text('Generate a Key'), findsNothing);
      expect(
        find.text('No SSH keys found. Add keys in the Keys section.'),
        findsNothing,
      );

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('deploy-key'), findsWidgets);
    },
  );

  testWidgets('editing: a deleted selected key is shown as unselected', (
    tester,
  ) async {
    final existing = Connection(
      id: 'c1',
      name: 'Server',
      host: 'host',
      username: 'user',
      authMethod: 'key',
      keyId: 'deleted-key',
      createdAt: DateTime(2026),
    );
    await _pumpForm(tester, existing: existing, keys: [_keyMeta('other-key')]);

    // 下拉里已经没有这把密钥：按未选择显示，不报错。
    expect(find.text('Select a key'), findsOneWidget);
    expect(find.text('other-key'), findsNothing);

    // 没有重新选择密钥时不能保存。
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Please select an SSH key'), findsOneWidget);
  });
}
