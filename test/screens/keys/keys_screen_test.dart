import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/navigation/current_tab_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/keys/keys_screen.dart';
import 'package:flutter_muxpod/services/connection/proxy_config.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StaticConnectionsNotifier extends ConnectionsNotifier {
  _StaticConnectionsNotifier(this.connections);

  final List<Connection> connections;

  @override
  ConnectionsState build() => ConnectionsState(connections: connections);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues({});
  });

  /// [connections] 是当前的连接列表（删除确认框要查哪些连接在用这把密钥）。
  Future<void> pumpKeysScreen(
    WidgetTester tester, {
    List<Connection> connections = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionsProvider.overrideWith(
            () => _StaticConnectionsNotifier(connections),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: KeysScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows damaged keys dialog when a damaged key exists', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ssh_keys_meta': jsonEncode([
        {
          'id': 'k1',
          'name': 'damaged-key',
          'type': 'ed25519',
          'createdAt': '2026-01-01T00:00:00.000',
        },
      ]),
    });
    // 秘密鍵が保存されていない → 破損鍵として検出される
    SecureStorageService.setTestValues({});

    await pumpKeysScreen(tester);

    expect(find.text('破損した鍵が見つかりました'), findsOneWidget);
    expect(find.text('damaged-key'), findsWidgets);
  });

  testWidgets('does not show damaged keys dialog when all keys are healthy', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ssh_keys_meta': jsonEncode([
        {
          'id': 'k1',
          'name': 'healthy-key',
          'type': 'ed25519',
          'createdAt': '2026-01-01T00:00:00.000',
        },
      ]),
    });
    SecureStorageService.setTestValues({'privatekey_k1': 'PRIVATE_KEY'});

    await pumpKeysScreen(tester);

    expect(find.text('破損した鍵が見つかりました'), findsNothing);
  });

  testWidgets('deleting a damaged key from the dialog removes it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ssh_keys_meta': jsonEncode([
        {
          'id': 'k1',
          'name': 'damaged-key',
          'type': 'ed25519',
          'createdAt': '2026-01-01T00:00:00.000',
        },
      ]),
    });
    SecureStorageService.setTestValues({});

    await pumpKeysScreen(tester);

    // 破損鍵を選択して削除
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選択した鍵を削除'));
    await tester.pumpAndSettle();

    // モーダルが閉じ、一覧から削除される
    expect(find.text('破損した鍵が見つかりました'), findsNothing);
    expect(find.text('damaged-key'), findsNothing);
    expect(SecureStorageService().getPrivateKey('k1'), completion(isNull));
  });

  testWidgets('keeping a damaged key from the dialog leaves it in the list', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ssh_keys_meta': jsonEncode([
        {
          'id': 'k1',
          'name': 'damaged-key',
          'type': 'ed25519',
          'createdAt': '2026-01-01T00:00:00.000',
        },
      ]),
    });
    SecureStorageService.setTestValues({});

    await pumpKeysScreen(tester);

    // そのままにする → モーダルが閉じ、鍵は一覧に残る
    await tester.tap(find.text('そのままにする'));
    await tester.pumpAndSettle();

    expect(find.text('破損した鍵が見つかりました'), findsNothing);
    expect(find.text('damaged-key'), findsWidgets);
  });

  testWidgets('settings gear switches to the Settings tab', (tester) async {
    await pumpKeysScreen(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(KeysScreen)),
      listen: false,
    );
    expect(container.read(currentTabProvider), isNot(4));

    await tester.tap(find.byTooltip('設定'));
    await tester.pumpAndSettle();

    // 标签顺序: 3=Notify, 4=Settings。齿轮应切换到设置页。
    expect(container.read(currentTabProvider), 4);
  });

  testWidgets('delete confirmation lists the servers using the key', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'ssh_keys_meta': jsonEncode([
        {
          'id': 'k1',
          'name': 'deploy-key',
          'type': 'ed25519',
          'createdAt': '2026-01-01T00:00:00.000',
        },
      ]),
    });
    SecureStorageService.setTestValues({'privatekey_k1': 'PRIVATE_KEY'});

    await pumpKeysScreen(
      tester,
      connections: [
        Connection(
          id: 'c1',
          name: 'Web Server',
          host: 'web',
          username: 'user',
          authMethod: 'key',
          keyId: 'k1',
          createdAt: DateTime(2026),
        ),
        Connection(
          id: 'c2',
          name: 'Jump Target',
          host: 'target',
          username: 'user',
          createdAt: DateTime(2026),
          proxy: const ProxyConfig(
            hops: [
              ProxyHop(
                host: 'jump',
                username: 'user',
                authMethod: 'key',
                keyId: 'k1',
              ),
            ],
          ),
        ),
        Connection(
          id: 'c3',
          name: 'Unrelated',
          host: 'other',
          username: 'user',
          createdAt: DateTime(2026),
        ),
      ],
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('削除'));
    await tester.pumpAndSettle();

    // 直接使用这把密钥的服务器和经跳板机使用它的服务器都列出，无关的服务器不列。
    expect(find.text('この鍵を使用しているサーバー：'), findsOneWidget);
    expect(find.text('Web Server'), findsOneWidget);
    expect(find.text('Jump Target'), findsOneWidget);
    expect(find.text('Unrelated'), findsNothing);
  });

  testWidgets(
    'delete confirmation omits the server list when the key is unused',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'ssh_keys_meta': jsonEncode([
          {
            'id': 'k1',
            'name': 'unused-key',
            'type': 'ed25519',
            'createdAt': '2026-01-01T00:00:00.000',
          },
        ]),
      });
      SecureStorageService.setTestValues({'privatekey_k1': 'PRIVATE_KEY'});

      await pumpKeysScreen(
        tester,
        connections: [
          Connection(
            id: 'c3',
            name: 'Unrelated',
            host: 'other',
            username: 'user',
            createdAt: DateTime(2026),
          ),
        ],
      );

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('削除'));
      await tester.pumpAndSettle();

      expect(find.text('鍵を削除しますか？'), findsOneWidget);
      expect(find.text('この鍵を使用しているサーバー：'), findsNothing);
      expect(find.text('Unrelated'), findsNothing);
    },
  );
}
