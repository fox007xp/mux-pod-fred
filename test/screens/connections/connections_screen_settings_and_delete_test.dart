import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/navigation/current_tab_provider.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connections_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

import '../../fixtures/tmux/tmux_parser_fixtures.dart';
import '../../helpers/fake_ssh_client.dart';

class _StaticConnectionsNotifier extends ConnectionsNotifier {
  _StaticConnectionsNotifier(this.connection);

  final Connection connection;

  @override
  ConnectionsState build() => ConnectionsState(connections: [connection]);
}

/// 把给定会话作为初始状态的 [ActiveSessionsNotifier]。
class _SeededActiveSessionsNotifier extends ActiveSessionsNotifier {
  _SeededActiveSessionsNotifier(this.sessions);

  final List<ActiveSession> sessions;

  @override
  ActiveSessionsState build() => ActiveSessionsState(sessions: sessions);
}

Connection _connection(String id, String name) {
  return Connection(
    id: id,
    name: name,
    host: 'localhost',
    username: 'tester',
    createdAt: DateTime(2026),
  );
}

ActiveSession _session(String connectionId, String sessionName) {
  return ActiveSession(
    connectionId: connectionId,
    connectionName: 'Server $connectionId',
    host: '10.0.0.1',
    sessionName: sessionName,
    windowCount: 1,
    connectedAt: DateTime(2026),
  );
}

/// 渲染连接列表页，返回它的 [ProviderContainer]。
Future<ProviderContainer> _pumpConnectionsScreen(
  WidgetTester tester, {
  required Connection connection,
  required List<ActiveSession> sessions,
  FakeSshClient? client,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier(connection),
        ),
        activeSessionsProvider.overrideWith(
          () => _SeededActiveSessionsNotifier(sessions),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectionsScreen(
          sshClientFactory: client == null ? null : (_) async => client,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(ConnectionsScreen)),
    listen: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues(const {});
    addTearDown(() => SecureStorageService.setTestValues(null));
  });

  testWidgets('settings gear switches to the Settings tab', (tester) async {
    final container = await _pumpConnectionsScreen(
      tester,
      connection: _connection('connection-1', 'Test Server'),
      sessions: const [],
    );
    expect(container.read(currentTabProvider), isNot(4));

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    // 标签顺序: 3=Notify, 4=Settings。齿轮应切换到设置页。
    expect(container.read(currentTabProvider), 4);
  });

  testWidgets('deleting a server removes its sessions from the home list', (
    tester,
  ) async {
    // 被删除服务器（connection-1）的会话由展开卡片时的 list-sessions 应答登记，
    // 另一台服务器（connection-2）的会话放在初始状态里。
    final client = FakeSshClient();
    client.execOutputQueues['list-sessions'] = [kSessionOutput];
    final container = await _pumpConnectionsScreen(
      tester,
      connection: _connection('connection-1', 'Test Server'),
      sessions: [_session('connection-2', 'other-server-session')],
      client: client,
    );

    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(
      container
          .read(activeSessionsProvider)
          .getSessionsForConnection('connection-1'),
      isNotEmpty,
    );

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Connection'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Test Server deleted'), findsOneWidget);

    final sessions = container.read(activeSessionsProvider);
    expect(sessions.getSessionsForConnection('connection-1'), isEmpty);
    expect(sessions.getSessionsForConnection('connection-2'), hasLength(1));
  });
}
