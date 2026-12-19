// 审计项 15：前台服务因通知权限被拒而没启动时，orchestrator 在连接状态里记下
// 这件事，终端页据此提示一次。后台模式为"优先省电"、通知权限其实已授予、或
// 前台服务正常启动时都不记；一条连接之后的自动重连也不再记。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/providers/ssh_state.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

/// connect() 与 startShell() 直接当作成功的 fake。
class _ConnectOkClient extends SshClient {
  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    AppLocalizations? l10n,
    bool lightweight = false,
  }) async {}

  @override
  Future<void> startShell([
    ShellOptions options = const ShellOptions(),
  ]) async {}
}

void main() {
  final connection = Connection(
    id: 'c1',
    name: 'Server',
    host: 'target.test',
    port: 22,
    username: 'user',
    createdAt: DateTime(2025, 1, 1),
  );
  final options = SshConnectOptions(password: 'pw');

  final connectWays =
      <String, Future<void> Function(SshConnectionOrchestrator orchestrator)>{
        'connectWithoutShell': (o) =>
            o.connectWithoutShell(connection, options),
        'connect': (o) => o.connect(connection, options),
      };

  /// 前台服务启动结果、后台模式、通知权限都可调的 orchestrator。
  ({
    SshConnectionOrchestrator orchestrator,
    SshState Function() state,
    int Function() permissionChecks,
  })
  create({
    required bool serviceStarts,
    required BackgroundMode mode,
    required bool permissionGranted,
  }) {
    var state = const SshState();
    var permissionChecks = 0;
    final orchestrator = SshConnectionOrchestrator(
      getState: () => state,
      updateState: (reducer) => state = reducer(state),
      requestReconnect: () async => false,
      shouldScheduleNextAttempt: () => false,
      onLastConnected: (_) {},
      startForeground: (_, _, _) async => serviceStarts,
      stopForeground: () async {},
      currentBackgroundMode: () => mode,
      hasNotificationPermission: () async {
        permissionChecks++;
        return permissionGranted;
      },
      clientFactory: _ConnectOkClient.new,
    );
    return (
      orchestrator: orchestrator,
      state: () => state,
      permissionChecks: () => permissionChecks,
    );
  }

  for (final entry in connectWays.entries) {
    // 只有"优先省电"不提示，其余两种模式都要提示。
    for (final mode in [BackgroundMode.connection, BackgroundMode.balanced]) {
      test(
        '${entry.key} flags a denied notification permission in $mode mode',
        () async {
          final h = create(
            serviceStarts: false,
            mode: mode,
            permissionGranted: false,
          );

          await entry.value(h.orchestrator);

          expect(h.state().connectionState, SshConnectionState.connected);
          expect(h.state().isNotificationPermissionDenied, isTrue);
        },
      );
    }

    test('${entry.key} does not flag it in power saving mode', () async {
      final h = create(
        serviceStarts: false,
        mode: BackgroundMode.powerSaving,
        permissionGranted: false,
      );

      await entry.value(h.orchestrator);

      expect(h.state().isNotificationPermissionDenied, isFalse);
    });

    // 前台服务没起来不一定是通知权限的问题：权限已授予就不提示。
    test(
      '${entry.key} does not flag it when the permission is granted',
      () async {
        final h = create(
          serviceStarts: false,
          mode: BackgroundMode.connection,
          permissionGranted: true,
        );

        await entry.value(h.orchestrator);

        expect(h.state().isNotificationPermissionDenied, isFalse);
      },
    );

    test(
      '${entry.key} does not flag it when the foreground service starts',
      () async {
        final h = create(
          serviceStarts: true,
          mode: BackgroundMode.connection,
          permissionGranted: false,
        );

        await entry.value(h.orchestrator);

        expect(h.state().isNotificationPermissionDenied, isFalse);
        expect(h.permissionChecks(), 0);
      },
    );
  }

  test('the flag is not raised again by an automatic reconnect', () async {
    final h = create(
      serviceStarts: false,
      mode: BackgroundMode.connection,
      permissionGranted: false,
    );
    await h.orchestrator.connectWithoutShell(connection, options);
    expect(h.state().isNotificationPermissionDenied, isTrue);

    // 断开后自动重连成功：不再查权限，标志保持原样。
    await h.orchestrator.reconnectConnection();

    expect(h.permissionChecks(), 1);
    expect(h.state().isNotificationPermissionDenied, isTrue);
  });

  test('a new connection resets the flag', () async {
    var state = const SshState();
    var serviceStarts = false;
    final orchestrator = SshConnectionOrchestrator(
      getState: () => state,
      updateState: (reducer) => state = reducer(state),
      requestReconnect: () async => false,
      shouldScheduleNextAttempt: () => false,
      onLastConnected: (_) {},
      startForeground: (_, _, _) async => serviceStarts,
      stopForeground: () async {},
      currentBackgroundMode: () => BackgroundMode.connection,
      hasNotificationPermission: () async => false,
      clientFactory: _ConnectOkClient.new,
    );
    await orchestrator.connectWithoutShell(connection, options);
    expect(state.isNotificationPermissionDenied, isTrue);

    // 再次连接（例如用户点了重试），这次前台服务正常启动。
    serviceStarts = true;
    await orchestrator.connectWithoutShell(connection, options);

    expect(state.isNotificationPermissionDenied, isFalse);
  });

  // 权限只是用来决定要不要提示：查不到也不能把已经连上的连接变成错误。
  test('a failing permission query does not fail the connection', () async {
    var state = const SshState();
    final orchestrator = SshConnectionOrchestrator(
      getState: () => state,
      updateState: (reducer) => state = reducer(state),
      requestReconnect: () async => false,
      shouldScheduleNextAttempt: () => false,
      onLastConnected: (_) {},
      startForeground: (_, _, _) async => false,
      stopForeground: () async {},
      currentBackgroundMode: () => BackgroundMode.connection,
      hasNotificationPermission: () async => throw StateError('query failed'),
      clientFactory: _ConnectOkClient.new,
    );

    await orchestrator.connectWithoutShell(connection, options);

    expect(state.connectionState, SshConnectionState.connected);
    expect(state.error, isNull);
    expect(state.isNotificationPermissionDenied, isFalse);
  });
}
