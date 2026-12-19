// 审计项 3：服务器卡片会话面板的错误文本不带异常类名前缀。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connections_screen.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../fixtures/tmux/tmux_parser_fixtures.dart';
import '../../helpers/fake_ssh_client.dart';

class _StaticConnectionsNotifier extends ConnectionsNotifier {
  _StaticConnectionsNotifier(this.connection);

  final Connection connection;

  @override
  ConnectionsState build() => ConnectionsState(connections: [connection]);
}

class _EmptyActiveSessionsNotifier extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() => const ActiveSessionsState();
}

/// 只显示一张服务器卡片，展开它并读取会话列表。
Future<void> _expandCard(
  WidgetTester tester, {
  required Future<SshClient> Function(Connection connection) sshClientFactory,
}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier(
            Connection(
              id: 'connection-1',
              name: 'Test Server',
              host: 'localhost',
              username: 'tester',
              createdAt: DateTime(2026),
            ),
          ),
        ),
        activeSessionsProvider.overrideWith(_EmptyActiveSessionsNotifier.new),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectionsScreen(sshClientFactory: sshClientFactory),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Test Server'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'session load failure shows the message without the class name prefix',
    (tester) async {
      await _expandCard(
        tester,
        sshClientFactory: (_) async =>
            throw SshConnectionError('Connection failed: boom'),
      );

      expect(
        find.text('SshConnectionError: Connection failed: boom'),
        findsNothing,
      );
      expect(find.text('Connection failed: boom'), findsOneWidget);
    },
  );

  testWidgets(
    'session kill failure shows the message without the class name prefix',
    (tester) async {
      // 第 1 次连接（读取列表）成功，kill 确认后的第 2 次失败。
      final client = FakeSshClient();
      client.execOutputQueues['list-sessions'] = [kSessionOutput];
      var connects = 0;
      await _expandCard(
        tester,
        sshClientFactory: (_) async {
          if (++connects > 1) {
            throw SshConnectionError('Connection failed: boom');
          }
          client.setConnected(SshConnectionState.connected);
          return client;
        },
      );
      expect(find.text('mysession'), findsOneWidget);

      await tester.tap(find.byTooltip('Kill session').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Kill'));
      await tester.pumpAndSettle();

      expect(connects, 2);
      expect(
        find.text('SshConnectionError: Connection failed: boom'),
        findsNothing,
      );
      expect(find.text('Connection failed: boom'), findsOneWidget);
    },
  );
}
