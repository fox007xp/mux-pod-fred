// 审计项 3 之二：主机密钥变更提示原样到达通信错误面板；认证失败时面板给出
// "编辑服务器"入口，点击进入该连接的编辑表单。
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_screen.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/connection/proxy_config.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_parity_pump.dart';
import '../../services/ssh/helpers/ssh_client_fakes.dart'
    show FakeRawSshClient, FakeSocket;

final _panel = find.byKey(const Key('comm_error_panel'));
final _editServer = find.text('Edit server');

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

/// 把连接交给真实的 [SshConnectionOrchestrator]，只替换 SSH 客户端的生成。
class _OrchestratedSshNotifier extends FakeSshNotifier {
  _OrchestratedSshNotifier(this.clientFactory);

  final SshClient Function() clientFactory;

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
        clientFactory: clientFactory,
      );

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);
}

/// 首次连接成功，重连时认证失败的 notifier。重连交给真实的 orchestrator。
class _ReconnectAuthFailingSshNotifier extends FakeSshNotifier {
  _ReconnectAuthFailingSshNotifier(
    FakeSshClient firstClient,
    this.reconnectError,
  ) : super(client: firstClient);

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
        // 第 1 个客户端用于终端初始化，第 2 个的 connect 会认证失败。
        clientFactory: () => _createdClients++ == 0
            ? client!
            : _FailingConnectClient(reconnectError),
      );

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);

  /// 执行重连，并让第 2 个客户端认证失败。
  Future<void> reconnectAndFail() async {
    state = state.copyWith(isReconnecting: true);
    await _orchestrator.reconnectConnection();
  }
}

/// connectWithoutShell 直接抛出认证错误的 notifier（连接建立之前就失败）。
class _ThrowingSshNotifier extends FakeSshNotifier {
  _ThrowingSshNotifier(this.error);

  final Object error;
  int connectCalls = 0;

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) async {
    connectCalls++;
    throw error;
  }
}

/// 主机密钥与已保存的不一致时，照 dartssh2 的实际行为失败的真实 SshClient。
///
/// dartssh2 在 onVerifyHostKey 返回 false 后关闭传输层，authenticated 以
/// SSHAuthAbortError 结束。
SshClient _hostKeyChangedClient() {
  return SshClient(
    connectionFactory:
        (host, port, username, options, onAuthenticated, verify) async {
          final accepted = await verify(
            'ssh-ed25519',
            Uint8List.fromList(utf8.encode('SHA256:changedfingerprint456')),
          );
          if (!accepted) {
            throw SSHAuthAbortError(
              'Connection closed before authentication',
              SSHHostkeyError('Hostkey verification failed'),
            );
          }
          final raw = FakeRawSshClient();
          onAuthenticated();
          raw.authentication.complete();
          return (socket: FakeSocket(), client: raw);
        },
  );
}

/// 展开通信错误面板，让详情文本显示出来。
Future<void> _expandCommErrorPanel(WidgetTester tester) async {
  expect(_panel, findsOneWidget);
  await tester.tap(
    find.descendant(of: _panel, matching: find.byIcon(Icons.expand_more)),
  );
  await tester.pump();
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets(
    'authentication failure offers Edit server, which opens the edit form '
    'of this connection',
    (tester) async {
      // 走真实的 orchestrator：密码或密钥被拒的异常在它那里被转成文本，
      // 终端只能靠 state 上的标记判断这是认证失败。
      final notifier = _OrchestratedSshNotifier(
        () => _FailingConnectClient(
          SshAuthenticationError(l10n.connTestAuthFailed('Permission denied')),
        ),
      );
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        sshNotifierFactory: (_) => notifier,
      );

      expect(_panel, findsOneWidget);
      expect(_editServer.hitTestable(), findsOneWidget);

      // 点击后进入该连接（test-conn）的编辑表单。
      await tester.tap(_editServer);
      await tester.pumpAndSettle();
      final form = find.byType(ConnectionFormScreen);
      expect(form, findsOneWidget);
      expect(
        tester.widget<ConnectionFormScreen>(form).connectionId,
        'test-conn',
      );

      // 表单保存后以 pop(true) 关闭，回到终端，面板还在。
      Navigator.of(tester.element(form)).pop(true);
      await tester.pumpAndSettle();
      expect(form, findsNothing);
      expect(_panel, findsOneWidget);
      expect(find.text('Reconnect now'), findsOneWidget);
    },
  );

  testWidgets(
    'an authentication error thrown before connecting offers Edit server, '
    'and Reconnect now works after editing',
    (tester) async {
      final notifier = _ThrowingSshNotifier(
        SshAuthenticationError('Private key is not readable.'),
      );
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        sshNotifierFactory: (_) => notifier,
      );

      expect(_panel, findsOneWidget);
      expect(find.text('Authentication failed'), findsWidgets);
      expect(_editServer.hitTestable(), findsOneWidget);

      // 进编辑表单，保存后回到终端，再点"立即重连"会重新走连接流程。
      await tester.tap(_editServer);
      await tester.pumpAndSettle();
      final form = find.byType(ConnectionFormScreen);
      expect(form, findsOneWidget);
      // 表单保存后以 pop(true) 关闭。
      Navigator.of(tester.element(form)).pop(true);
      await tester.pumpAndSettle();
      expect(form, findsNothing);

      final before = notifier.connectCalls;
      await tester.tap(find.text('Reconnect now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(notifier.connectCalls, greaterThan(before));
    },
  );

  testWidgets('other connection failures do not offer Edit server', (
    tester,
  ) async {
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      sshNotifierFactory: (_) => _OrchestratedSshNotifier(
        () => _FailingConnectClient(
          SshConnectionError(
            l10n.connTestConnectionFailed('Connection refused'),
          ),
        ),
      ),
    );

    expect(_panel, findsOneWidget);
    expect(_editServer, findsNothing);
    expect(find.text('Reconnect now'), findsOneWidget);
  });

  testWidgets('a jump host configuration error offers Edit server', (
    tester,
  ) async {
    // 经由跳板机连接、但跳板机密码没有保存：连接建立之前就失败，错误直接
    // 抛到终端（不经过 orchestrator）。
    final jumpConnection = Connection(
      id: 'test-conn',
      name: 'Via jump host',
      host: 'target.test',
      port: 22,
      username: 'user',
      authMethod: 'password',
      proxy: const ProxyConfig(
        hops: [ProxyHop(host: 'jump.test', username: 'jumper')],
      ),
      createdAt: DateTime(2025, 1, 1),
    );
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      connection: jumpConnection,
      sshNotifierFactory: (_) => _OrchestratedSshNotifier(
        () => _FailingConnectClient(SshConnectionError('unreachable')),
      ),
    );

    expect(_panel, findsOneWidget);
    await _expandCommErrorPanel(tester);
    expect(
      find.textContaining(
        l10n.connProxyCredentialMissing('jump.test'),
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(_editServer.hitTestable(), findsOneWidget);
  });

  testWidgets('a jump host connection failure offers Edit server', (
    tester,
  ) async {
    // 跳板机认证失败发生在 SSH 连接阶段：异常先被 orchestrator 转成文本，
    // 终端走通用分支。
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      sshNotifierFactory: (_) => _OrchestratedSshNotifier(
        () => _FailingConnectClient(
          SshProxyConnectionError(l10n.connProxyAuthFailed('jump.test', 22)),
        ),
      ),
    );

    expect(_panel, findsOneWidget);
    await _expandCommErrorPanel(tester);
    expect(
      find.textContaining(
        l10n.connProxyAuthFailed('jump.test', 22),
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(_editServer.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'authentication failure during reconnect does not offer Edit server',
    (tester) async {
      // 这个面板的"立即重连"走 sshProvider.reconnectNow()，用的是上次连接时缓存的
      // 凭据，改完服务器设置也不会生效，所以这里不给"编辑服务器"入口。
      late final _ReconnectAuthFailingSshNotifier notifier;
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        clientFactory: _ConnectOkClient.new,
        sshNotifierFactory: (client) =>
            notifier = _ReconnectAuthFailingSshNotifier(
              client,
              SshAuthenticationError(
                l10n.connTestAuthFailed('Permission denied'),
              ),
            ),
      );
      expect(_panel, findsNothing);

      // 重连是异步处理，用 runAsync 执行，完成后再推进渲染。
      await tester.runAsync(notifier.reconnectAndFail);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(_panel, findsOneWidget);
      await _expandCommErrorPanel(tester);
      expect(
        find.textContaining(
          l10n.sshReconnectFailed(l10n.connTestAuthFailed('Permission denied')),
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(_editServer, findsNothing);
      expect(find.text('Reconnect now'), findsOneWidget);
    },
  );

  testWidgets(
    'a changed host key shows the localized hint as is, without Edit server',
    (tester) async {
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        // 已保存的指纹与服务器现在提供的不一致。
        secureStorageValues: const {
          'password_test-conn': 'pw',
          'hostkey_testhost_22_ssh-ed25519': 'SHA256:savedfingerprint123',
        },
        sshNotifierFactory: (_) =>
            _OrchestratedSshNotifier(_hostKeyChangedClient),
      );
      await _expandCommErrorPanel(tester);

      expect(
        find.textContaining(l10n.sshHostKeyChanged, findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          l10n.connTestConnectionFailed(l10n.sshHostKeyChanged),
          findRichText: true,
        ),
        findsNothing,
      );
      expect(_editServer, findsNothing);
    },
  );
}
