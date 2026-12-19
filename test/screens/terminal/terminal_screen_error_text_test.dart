// 审计项 3：终端通信错误面板的异常详情不带异常类名前缀。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_parity_pump.dart';
import '../../helpers/terminal_test_scaffold.dart';

/// connect() 总是抛出 [error] 的 fake。
class _FailingConnectClient extends SshClient {
  _FailingConnectClient(this.error);

  final Object error;

  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    AppLocalizations? l10n,
    bool lightweight = false,
  }) async {
    throw error;
  }
}

/// connect() 直接当作成功的 fake，用来让终端完成初始化。
class _ConnectOkClient extends FakeSshClient {
  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    AppLocalizations? l10n,
    bool lightweight = false,
  }) async {
    setConnected(SshConnectionState.connected);
  }
}

/// 把 connectWithoutShell 交给真实的 [SshConnectionOrchestrator]，
/// 只让 SSH 连接失败的 notifier。
class _OrchestratedSshNotifier extends FakeSshNotifier {
  _OrchestratedSshNotifier(this.connectError);

  final Object connectError;

  late final SshConnectionOrchestrator _orchestrator =
      SshConnectionOrchestrator(
        getState: () => state,
        updateState: (transform) => state = transform(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async => true,
        stopForeground: () async {},
        currentBackgroundMode: () => BackgroundMode.powerSaving,
        hasNotificationPermission: () async => true,
        clientFactory: () => _FailingConnectClient(connectError),
      );

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);
}

/// 首次连接用 [firstClient] 成功，重连时让第二个客户端抛出 [reconnectError] 的
/// notifier。连接处理交给真实的 [SshConnectionOrchestrator]。
class _ReconnectFailingSshNotifier extends FakeSshNotifier {
  _ReconnectFailingSshNotifier(FakeSshClient firstClient, this.reconnectError)
    : super(client: firstClient);

  final Object reconnectError;
  int _createdClients = 0;

  late final SshConnectionOrchestrator _orchestrator =
      SshConnectionOrchestrator(
        getState: () => state,
        updateState: (transform) => state = transform(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async => true,
        stopForeground: () async {},
        currentBackgroundMode: () => BackgroundMode.powerSaving,
        hasNotificationPermission: () async => true,
        // 第 1 个客户端用于终端初始化，第 2 个的 connect 会失败。
        clientFactory: () => _createdClients++ == 0
            ? client!
            : _FailingConnectClient(reconnectError),
      );

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);

  /// 执行重连，并让第 2 个客户端失败。
  ///
  /// 真实流程里，重连策略会先置位 isReconnecting 再发起重连。这里照做，
  /// 以满足终端显示面板的条件（session_lifecycle.dart）。
  Future<void> reconnectAndFail() async {
    state = state.copyWith(isReconnecting: true);
    await _orchestrator.reconnectConnection();
  }
}

/// 展开通信错误面板，让详情文本显示出来。
Future<void> _expandCommErrorPanel(WidgetTester tester) async {
  final panel = find.byKey(const Key('comm_error_panel'));
  expect(panel, findsOneWidget);
  await tester.tap(
    find.descendant(of: panel, matching: find.byIcon(Icons.expand_more)),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'initial connection failure shows the error without the class name prefix',
    (tester) async {
      // 用不存在的连接 ID 让首次连接失败。connectAndSetup 的 catch 收到
      // Exception('Connection not found')，并把它显示在面板详情里。
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connectionId: 'no-such-conn',
      );
      await _expandCommErrorPanel(tester);

      expect(find.textContaining('Connection not found'), findsOneWidget);
      expect(
        find.textContaining('Exception: Connection not found'),
        findsNothing,
      );
    },
  );

  testWidgets('SSH connection failure shows no class name in the error panel', (
    tester,
  ) async {
    // 真实的 orchestrator 接住 SSH 连接失败，把错误存进 state.error，再由
    // connectAndSetup 显示到面板（抛出的错误与 SshClient.connect 包装后的
    // 格式一致："Connection failed: …"）。
    final l10n = lookupAppLocalizations(const Locale('en'));
    final notifier = _OrchestratedSshNotifier(
      SshConnectionError(l10n.connTestConnectionFailed('Connection refused')),
    );
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      sshNotifierFactory: (_) => notifier,
    );
    await _expandCommErrorPanel(tester);

    expect(find.textContaining('Connection refused'), findsWidgets);
    expect(find.textContaining('SshConnectionError'), findsNothing);
    expect(find.textContaining('Exception:'), findsNothing);
  });

  testWidgets('reconnect failure shows no class name in the error panel', (
    tester,
  ) async {
    // 首次连接成功，之后的重连交给真实的 orchestrator 并失败。
    // state.error 由 session_lifecycle 的监听显示到面板详情里。
    late final _ReconnectFailingSshNotifier notifier;
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      clientFactory: _ConnectOkClient.new,
      sshNotifierFactory: (client) => notifier = _ReconnectFailingSshNotifier(
        client,
        SshConnectionError('boom'),
      ),
    );
    expect(find.byKey(const Key('comm_error_panel')), findsNothing);

    // 重连是异步处理，用 runAsync 执行，完成后再推进渲染。
    await tester.runAsync(notifier.reconnectAndFail);
    await tester.pump();
    await _expandCommErrorPanel(tester);

    expect(find.textContaining('SshConnectionError'), findsNothing);
    expect(find.textContaining('Reconnect failed: boom'), findsWidgets);
  });
}
