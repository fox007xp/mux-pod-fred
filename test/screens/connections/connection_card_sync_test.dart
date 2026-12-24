import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/connections/connections_screen.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../fixtures/tmux/tmux_parser_fixtures.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';

class _StaticConnectionsNotifier extends ConnectionsNotifier {
  _StaticConnectionsNotifier(this.connection);

  final Connection connection;

  @override
  ConnectionsState build() => ConnectionsState(connections: [connection]);
}

/// 使用真实 updateSessionsFromDomain 回写逻辑（验证卡片刷新回写不会造成循环拉取），
/// 同时提供测试方法模拟「终端连接成功后写入活跃会话」。
class _SyncActiveSessionsNotifier extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() => const ActiveSessionsState();

  void simulateTerminalSessionConnected() {
    state = state.copyWith(
      sessions: [
        ...state.sessions,
        ActiveSession(
          connectionId: 'connection-1',
          connectionName: 'Test Server',
          host: 'localhost',
          sessionName: 'mysession',
          sessionId: r'$0',
          windowCount: 3,
          connectedAt: DateTime(2026, 12, 24),
        ),
      ],
    );
  }
}

/// 预置历史活跃会话：模拟手机本地缓存里本来就有同一会话（重连时签名不变）
class _HistoryActiveSessionsNotifier extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() => ActiveSessionsState(
    sessions: [
      ActiveSession(
        connectionId: 'connection-1',
        connectionName: 'Test Server',
        host: 'localhost',
        sessionName: 'mysession',
        sessionId: r'$0',
        windowCount: 1,
        connectedAt: DateTime(2026, 12, 20),
      ),
    ],
  );
}

class _ControllableSshNotifier extends FakeSshNotifier {
  _ControllableSshNotifier() : super(client: null);

  void emitConnectionState(SshConnectionState state) {
    this.state = this.state.copyWith(connectionState: state);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('展开面板报错后，活跃会话同步更新会自动重拉并清掉过期错误且不循环拉取', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final connection = Connection(
      id: 'connection-1',
      name: 'Test Server',
      host: 'localhost',
      username: 'tester',
      createdAt: DateTime(2026),
    );
    final client = FakeSshClient();
    client.execOutputQueues['list-sessions'] = [
      for (var i = 0; i < 20; i++) kSessionOutput,
    ];

    var connectAttempts = 0;
    late _SyncActiveSessionsNotifier activeNotifier;
    final container = ProviderContainer(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier(connection),
        ),
        activeSessionsProvider.overrideWith(
          () => activeNotifier = _SyncActiveSessionsNotifier(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsScreen(
            sshClientFactory: (_) async {
              connectAttempts++;
              if (connectAttempts == 1) {
                throw SshConnectionError('Connection failed: boom');
              }
              client.setConnected(SshConnectionState.connected);
              return client;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 展开卡片，第一次拉会话失败，显示错误红字
    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(find.text('Connection failed: boom'), findsOneWidget);
    expect(connectAttempts, 1);

    // 模拟用户在终端连上了会话后返回列表（活跃会话 provider 更新）
    activeNotifier.simulateTerminalSessionConnected();
    await tester.pumpAndSettle();

    // 卡片应已自动同步：过期错误消失，会话列表出现
    expect(find.text('Connection failed: boom'), findsNothing);
    expect(find.text('mysession'), findsOneWidget);

    // 卡片拉取成功后会回写 activeSessionsProvider，签名不变时不应再次触发循环拉取
    final attemptsAfterSync = connectAttempts;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(connectAttempts, attemptsAfterSync, reason: '同步完成后不应因自身回写反复重拉会话');
  });

  testWidgets('卡片未展开时活跃会话变化不触发后台拉取，折叠后重新展开能拉到最新会话', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final connection = Connection(
      id: 'connection-1',
      name: 'Test Server',
      host: 'localhost',
      username: 'tester',
      createdAt: DateTime(2026),
    );
    final client = FakeSshClient();
    client.execOutputQueues['list-sessions'] = [
      for (var i = 0; i < 10; i++) kSessionOutput,
    ];

    var connects = 0;
    late _SyncActiveSessionsNotifier activeNotifier;
    final container = ProviderContainer(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier(connection),
        ),
        activeSessionsProvider.overrideWith(
          () => activeNotifier = _SyncActiveSessionsNotifier(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsScreen(
            sshClientFactory: (_) async {
              connects++;
              client.setConnected(SshConnectionState.connected);
              return client;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(connects, 0);

    // 未展开时外部会话变化不应拉起后台 SSH 拉会话
    activeNotifier.simulateTerminalSessionConnected();
    await tester.pumpAndSettle();
    expect(connects, 0, reason: '未展开的卡片不应因活跃会话变化在后台发起拉取');

    // 展开后拉到会话；折叠再展开应重新拉取而非只读旧缓存
    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(find.text('mysession'), findsOneWidget);
    final afterFirstExpand = connects;

    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(connects, greaterThan(afterFirstExpand));
    expect(find.text('mysession'), findsOneWidget);
  });

  testWidgets('本地已有同名历史会话缓存时，主 SSH 连接恢复 connected 也会触发卡片重拉清掉报错', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final connection = Connection(
      id: 'connection-1',
      name: 'Test Server',
      host: 'localhost',
      username: 'tester',
      createdAt: DateTime(2026),
    );
    final client = FakeSshClient();
    client.execOutputQueues['list-sessions'] = [
      for (var i = 0; i < 10; i++) kSessionOutput,
    ];

    var connects = 0;
    final sshNotifier = _ControllableSshNotifier();
    final container = ProviderContainer(
      overrides: [
        connectionsProvider.overrideWith(
          () => _StaticConnectionsNotifier(connection),
        ),
        activeSessionsProvider.overrideWith(_HistoryActiveSessionsNotifier.new),
        sshProvider.overrideWith(() => sshNotifier),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsScreen(
            sshClientFactory: (_) async {
              connects++;
              if (connects == 1) {
                throw SshConnectionError('Connection failed: boom');
              }
              client.setConnected(SshConnectionState.connected);
              return client;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(find.text('Connection failed: boom'), findsOneWidget);

    // 模拟用户在终端重连上同一个会话：活跃会话列表签名不变（还是那一条 mysession），
    // 但全局主 SSH 连接从断开恢复为 connected。
    sshNotifier.emitConnectionState(SshConnectionState.connecting);
    await tester.pump();
    sshNotifier.emitConnectionState(SshConnectionState.connected);
    await tester.pumpAndSettle();

    expect(find.text('Connection failed: boom'), findsNothing);
    expect(find.text('mysession'), findsOneWidget);

    // 重拉稳定后不应反复发请求
    final after = connects;
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(connects, after);
  });

  testWidgets('展开面板内刷新与结束会话按钮触控尺寸至少 48x48dp（360 小屏不溢出）', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final connection = Connection(
      id: 'connection-1',
      name: 'Test Server',
      host: 'localhost',
      username: 'tester',
      createdAt: DateTime(2026),
    );
    final client = FakeSshClient();
    client.execOutputQueues['list-sessions'] = [kSessionOutput];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionsProvider.overrideWith(
            () => _StaticConnectionsNotifier(connection),
          ),
          activeSessionsProvider.overrideWith(_EmptyActiveSessions.new),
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
    await tester.tap(find.text('Test Server'));
    await tester.pumpAndSettle();
    expect(find.text('mysession'), findsOneWidget);

    for (final finder in [
      find.byTooltip('Reload sessions'),
      find.byTooltip('Kill session').first,
    ]) {
      final iconButton = find
          .ancestor(of: finder, matching: find.byType(IconButton))
          .first;
      expect(iconButton, findsOneWidget);
      final size = tester.getSize(iconButton);
      expect(
        size.width,
        greaterThanOrEqualTo(48.0),
        reason: 'IconButton 宽度应 ≥48dp，实测 $size',
      );
      expect(
        size.height,
        greaterThanOrEqualTo(48.0),
        reason: 'IconButton 高度应 ≥48dp，实测 $size',
      );
    }
    expect(tester.takeException(), isNull);
  });
}

class _EmptyActiveSessions extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() => const ActiveSessionsState();

  @override
  void updateWindowCount(
    String connectionId,
    String sessionName,
    int windowCount, {
    String? sessionId,
  }) {}
}
