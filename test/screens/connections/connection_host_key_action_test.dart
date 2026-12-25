import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connections_screen.dart';
import 'package:flutter_muxpod/screens/settings/category_detail_screen.dart';
import 'package:flutter_muxpod/screens/settings/settings_category.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

class _SingleConnectionNotifier extends ConnectionsNotifier {
  _SingleConnectionNotifier(this.connection);

  final Connection connection;

  @override
  ConnectionsState build() => ConnectionsState(connections: [connection]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpCard(
    WidgetTester tester,
    Future<SshClient> Function() onConnect,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final connection = Connection(
      id: 'connection-1',
      name: 'Test Server',
      host: 'localhost',
      username: 'tester',
      createdAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionsProvider.overrideWith(
            () => _SingleConnectionNotifier(connection),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsScreen(sshClientFactory: (_) => onConnect()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'host key changed error shows button that opens clearHostKeys setting',
    (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      await pumpCard(tester, () async {
        throw SshHostKeyChangedError(l10n.sshHostKeyChanged);
      });

      expect(find.text(l10n.sshHostKeyChanged), findsOneWidget);
      final button = find.byKey(const ValueKey('openHostKeySettings'));
      expect(button, findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();

      final detailFinder = find.byType(SettingsCategoryDetailScreen);
      expect(detailFinder, findsOneWidget);
      final detail = tester.widget<SettingsCategoryDetailScreen>(detailFinder);
      expect(detail.category, SettingsCategory.connection);
      expect(detail.initialItemId, 'clearHostKeys');
    },
  );

  testWidgets('ordinary connection error does not show host key button', (
    tester,
  ) async {
    await pumpCard(tester, () async {
      throw SshConnectionError('Connection failed: boom');
    });

    expect(find.text('Connection failed: boom'), findsOneWidget);
    expect(find.byKey(const ValueKey('openHostKeySettings')), findsNothing);
  });

  testWidgets('successful reload clears host key error and action button', (
    tester,
  ) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    var attempts = 0;
    await pumpCard(tester, () async {
      attempts++;
      if (attempts == 1) {
        throw SshHostKeyChangedError(l10n.sshHostKeyChanged);
      }
      throw SshConnectionError('Connection failed: still offline');
    });
    expect(find.byKey(const ValueKey('openHostKeySettings')), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.connReloadSessions));
    await tester.pumpAndSettle();

    expect(find.text('Connection failed: still offline'), findsOneWidget);
    expect(find.byKey(const ValueKey('openHostKeySettings')), findsNothing);
  });
}
