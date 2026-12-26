import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/connections/connections_screen.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar.dart';

import '../../helpers/fake_settings_notifier.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/fake_tmux_notifier.dart';

// G4 实测证据 fixture（/tmp/herdr-lab/work/evidence/read/12_api_snapshot.json）
const kHerdrSnapshotFixture =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
    '"focused_workspace_id":"w1","layouts":[],'
    '"panes":[{"agent_status":"unknown","cwd":"/tmp","focused":true,'
    '"foreground_cwd":"/tmp","pane_id":"w1:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_6586edf6f766f1","workspace_id":"w1"}],"protocol":17,'
    '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
    '"pane_count":1,"tab_id":"w1:t1","workspace_id":"w1"}],'
    '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
    '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
    '"pane_count":1,"tab_count":1,"workspace_id":"w1"}]},'
    '"type":"session_snapshot"}}';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 避免 TerminalScreen 的 _getAuthOptions 访问 platform channel
    // 将 SecureStorage 设为测试值模式（与 TerminalTestScaffold 相同）。
    SecureStorageService.setTestValues(const {});
    addTearDown(() => SecureStorageService.setTestValues(null));
  });

  testWidgets(
    'herdr connection expands to a session list with workspace operations '
    'enabled (T16/Q-05)',
    (tester) async {
      final connection = Connection(
        id: 'connection-herdr',
        name: 'Herdr Server',
        host: 'localhost',
        username: 'tester',
        multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
        createdAt: DateTime(2026),
      );
      final client = FakeSshClient();
      client.execOutputs['herdr api snapshot'] = kHerdrSnapshotFixture;
      client.execOutputs['herdr pane read'] = 'hello\nworld\n';

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectionsProvider.overrideWith(
              () => _StaticConnectionsNotifier(connection),
            ),
            activeSessionsProvider.overrideWith(
              () => _EmptyActiveSessionsNotifier(),
            ),
            sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
            settingsProvider.overrideWith(
              () => FakeSettingsNotifier(
                settings: const AppSettings(keepScreenOn: false),
              ),
            ),
            tmuxProvider.overrideWith(
              () => FakeTmuxNotifier(initialState: const TmuxState()),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ConnectionsScreen(
              sshClientFactory: (_) async {
                client.setConnected(SshConnectionState.connected);
                return client;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Herdr Server'));
      await tester.pumpAndSettle();

      // 共通 domain 表示: workspace label → session 名、tab_count → window 数
      expect(find.text('lab-ws1'), findsOneWidget);
      expect(find.text('1 windows'), findsOneWidget);

      // 连接状态展示：只显示 Attached 徽标，不再出现多余徽标。
      expect(find.text('Attached'), findsOneWidget);

      // 启用 workspace 操作（New Workspace / Kill workspace）。
      expect(find.text('New Workspace'), findsOneWidget);
      expect(find.byTooltip('Kill workspace'), findsOneWidget);

      // 快照命令已执行
      expect(
        client.execCommands.any((c) => c.contains('herdr api snapshot')),
        isTrue,
      );

      // 点击后打开 TerminalScreen（支持交互操作）
      await tester.tap(find.text('lab-ws1'));
      // 只推进路由动画、连接建立和首次轮询所需的时间
      // （实时轮询持续运行，因此不能用 pumpAndSettle）
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(TerminalScreen), findsOneWidget);

      // 不显示未连接横幅，而是显示操作键栏（SpecialKeysBar）。
      expect(find.text('Not connected — viewing only'), findsNothing);
      expect(find.byType(SpecialKeysBar), findsOneWidget);
    },
  );

  testWidgets(
    'herdr New Workspace creates a workspace via workspace create and refreshes '
    'the list (T16/Q-05)',
    (tester) async {
      final connection = Connection(
        id: 'connection-herdr',
        name: 'Herdr Server',
        host: 'localhost',
        username: 'tester',
        multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
        createdAt: DateTime(2026),
      );
      final client = FakeSshClient();
      // 创建后的 snapshot 包含新的 workspace（w2 / api）。
      client.execOutputs['herdr api snapshot'] = kHerdrSnapshotFixture;
      client.execOutputs['herdr pane read'] = 'hello\n';
      client.execOutputQueues['herdr api snapshot'] = [
        kHerdrSnapshotFixture,
        '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
            '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
            '"focused_workspace_id":"w1","layouts":[],'
            '"panes":[{"agent_status":"unknown","cwd":"/tmp","focused":true,'
            '"foreground_cwd":"/tmp","pane_id":"w1:p1","revision":0,'
            '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
            '"viewport_rows":23},"tab_id":"w1:t1",'
            '"terminal_id":"term_1","workspace_id":"w1"},'
            '{"agent_status":"unknown","cwd":"/root","focused":false,'
            '"foreground_cwd":"/root","pane_id":"w2:p1","revision":0,'
            '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
            '"viewport_rows":23},"tab_id":"w2:t1",'
            '"terminal_id":"term_2","workspace_id":"w2"}],"protocol":17,'
            '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
            '"pane_count":1,"tab_id":"w1:t1","workspace_id":"w1"},'
            '{"agent_status":"unknown","focused":false,"label":"1","number":1,'
            '"pane_count":1,"tab_id":"w2:t1","workspace_id":"w2"}],'
            '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
            '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
            '"pane_count":1,"tab_count":1,"workspace_id":"w1"},'
            '{"active_tab_id":"w2:t1","agent_status":"unknown","focused":false,'
            '"label":"api","number":2,"pane_count":1,"tab_count":1,'
            '"workspace_id":"w2"}]},"type":"session_snapshot"}}',
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectionsProvider.overrideWith(
              () => _StaticConnectionsNotifier(connection),
            ),
            activeSessionsProvider.overrideWith(
              () => _EmptyActiveSessionsNotifier(),
            ),
            sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
            settingsProvider.overrideWith(
              () => FakeSettingsNotifier(
                settings: const AppSettings(keepScreenOn: false),
              ),
            ),
            tmuxProvider.overrideWith(
              () => FakeTmuxNotifier(initialState: const TmuxState()),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ConnectionsScreen(
              sshClientFactory: (_) async {
                client.setConnected(SshConnectionState.connected);
                return client;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Herdr Server'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('New Workspace'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'api');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      // 应发出 `herdr workspace create` 命令。
      expect(
        client.execCommands.any(
          (c) => c.contains('herdr workspace create') && c.contains('api'),
        ),
        isTrue,
        reason: 'herdr 的 New Workspace 应发出 workspace create',
      );

      // 列表重新拉取并显示新建的 workspace（api）。
      expect(find.text('api'), findsOneWidget);
      expect(find.text('lab-ws1'), findsOneWidget);
    },
  );

  testWidgets(
    'herdr Kill Workspace confirms the chain close and closes the workspace '
    '(T16/Q-05)',
    (tester) async {
      final connection = Connection(
        id: 'connection-herdr',
        name: 'Herdr Server',
        host: 'localhost',
        username: 'tester',
        multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
        createdAt: DateTime(2026),
      );
      final client = FakeSshClient();
      client.execOutputs['herdr api snapshot'] = kHerdrSnapshotFixture;
      client.execOutputs['herdr pane read'] = 'hello\n';
      // kill 之后的 snapshot 中该 workspace 消失。
      client.execOutputQueues['herdr api snapshot'] = [
        kHerdrSnapshotFixture,
        '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
            '"focused_pane_id":null,"focused_tab_id":null,'
            '"focused_workspace_id":null,"layouts":[],"panes":[],"protocol":17,'
            '"tabs":[],"version":"0.7.5","workspaces":[]},'
            '"type":"session_snapshot"}}',
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectionsProvider.overrideWith(
              () => _StaticConnectionsNotifier(connection),
            ),
            activeSessionsProvider.overrideWith(
              () => _EmptyActiveSessionsNotifier(),
            ),
            sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
            settingsProvider.overrideWith(
              () => FakeSettingsNotifier(
                settings: const AppSettings(keepScreenOn: false),
              ),
            ),
            tmuxProvider.overrideWith(
              () => FakeTmuxNotifier(initialState: const TmuxState()),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: ConnectionsScreen(
              sshClientFactory: (_) async {
                client.setConnected(SshConnectionState.connected);
                return client;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Herdr Server'));
      await tester.pumpAndSettle();

      // Kill workspace（连锁关闭警告对话框）。
      await tester.tap(find.byTooltip('Kill workspace'));
      await tester.pumpAndSettle();
      expect(find.text('Close Workspace?'), findsOneWidget);
      expect(
        find.textContaining('All tabs and panes in this workspace'),
        findsOneWidget,
        reason: '显示连锁关闭警告（R2）',
      );

      // 取消时不会 close。
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        client.execCommands.any((c) => c.contains('herdr workspace close')),
        isFalse,
        reason: '取消时不发出 workspace close',
      );

      // 再次执行 Kill → Close 会发出 workspace close 并从列表消失。
      await tester.tap(find.byTooltip('Kill workspace'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(
        client.execCommands.any(
          (c) => c.contains('herdr workspace close') && c.contains('w1'),
        ),
        isTrue,
        reason: 'herdr 的 Kill Workspace 应发出 workspace close w1',
      );
      expect(find.text('lab-ws1'), findsNothing);
    },
  );

  testWidgets('tmux connection keeps the existing session UI unchanged', (
    tester,
  ) async {
    final connection = Connection(
      id: 'connection-tmux',
      name: 'Tmux Server',
      host: 'localhost',
      username: 'tester',
      multiplexer: const MultiplexerConfig.tmux(),
      createdAt: DateTime(2026),
    );
    final client = FakeSshClient();
    client.execOutputs['list-sessions'] =
        'mysession\x1f1735689700\x1f0\x1f1\x1f\$1\x1e';

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionsProvider.overrideWith(
            () => _StaticConnectionsNotifier(connection),
          ),
          activeSessionsProvider.overrideWith(
            () => _EmptyActiveSessionsNotifier(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsScreen(
            sshClientFactory: (_) async {
              client.setConnected(SshConnectionState.connected);
              return client;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tmux Server'));
    await tester.pumpAndSettle();

    // 保持原有 tmux 界面元素（New Session / Kill 按钮 / Attached 徽标）不变
    expect(find.text('mysession'), findsOneWidget);
    expect(find.text('New Session'), findsOneWidget);
    expect(find.byTooltip('Kill session'), findsOneWidget);
  });
}
