// P5：SshConnectionOrchestrator 测试（计划 §L4 测试 10，新增）。
// 职责：验证重连（reconnectConnection）时复用与第 1 次 connect 相同的
// proxy、keepalive 覆盖值 options。
// 不读取私有字段 _lastOptions，通过 fake SshClient 重连时实际收到的
// options 行为进行验证。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/providers/ssh_state.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';

/// 记录传给 connect 的 options 的 fake SshClient。
class RecordingSshClient extends SshClient {
  final connects = <SshConnectOptions>[];
  var failNextConnect = false;

  /// 若非 null，connect 每次都抛出该异常。
  Object? connectError;

  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    bool lightweight = false,
    AppLocalizations? l10n,
  }) async {
    connects.add(options);
    final error = connectError;
    if (error != null) {
      throw error;
    }
    if (failNextConnect) {
      failNextConnect = false;
      throw SshConnectionError('first attempt fails');
    }
  }
}

void main() {
  group('SshConnectionOrchestrator error text', () {
    final connection = Connection(
      id: 'c1',
      name: 'Server',
      host: 'target.test',
      port: 22,
      username: 'user',
      createdAt: DateTime(2025, 1, 1),
    );
    final options = SshConnectOptions(password: 'pw');

    /// 在客户端 connect 会抛出 [error] 的状态下执行 [connect] 并返回更新后的状态。
    Future<SshState> run(
      Future<void> Function(SshConnectionOrchestrator orchestrator) connect,
      Object error,
    ) async {
      var state = const SshState();
      final orchestrator = SshConnectionOrchestrator(
        getState: () => state,
        updateState: (reducer) => state = reducer(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async => true,
        stopForeground: () async {},
        currentBackgroundMode: () => BackgroundMode.powerSaving,
        hasNotificationPermission: () async => true,
        clientFactory: () => RecordingSshClient()..connectError = error,
      );
      await connect(orchestrator);
      return state;
    }

    final connectWays =
        <String, Future<void> Function(SshConnectionOrchestrator orchestrator)>{
          'connectWithoutShell': (o) =>
              o.connectWithoutShell(connection, options),
          'connect': (o) => o.connect(connection, options),
        };

    // // 因为 state.error 会直接显示在终端错误面板中，
    //     // 存储时不附加异常类名前缀。
    for (final entry in connectWays.entries) {
      test(
        '${entry.key} stores errors without the class name prefix',
        () async {
          final cases = [
            (
              SshConnectionError('Connection failed: boom'),
              'Connection failed: boom',
            ),
            (
              SshAuthenticationError('Authentication failed: denied'),
              'Authentication failed: denied',
            ),
            (Exception('boom'), 'boom'),
          ];
          for (final (error, expected) in cases) {
            final state = await run(entry.value, error);

            expect(state.connectionState, SshConnectionState.error);
            expect(state.error, expected);
          }
        },
      );

      // 审计项 3 之二：终端的错误面板靠这个标记决定是否给出"编辑服务器"入口
      //（异常类型在这里被转成文本，之后无法再判断）。
      test('${entry.key} marks an authentication failure', () async {
        final auth = await run(
          entry.value,
          SshAuthenticationError('Authentication failed: denied'),
        );
        expect(auth.isAuthFailure, isTrue);

        final other = await run(
          entry.value,
          SshConnectionError('Connection failed: boom'),
        );
        expect(other.isAuthFailure, isFalse);
      });

      // 跳板机的连接或认证失败同样要改服务器设置，终端靠这个标记给出入口。
      test('${entry.key} marks a jump host failure', () async {
        final proxy = await run(
          entry.value,
          SshProxyConnectionError('Authentication to jump host failed'),
        );
        expect(proxy.isProxyFailure, isTrue);

        final other = await run(
          entry.value,
          SshConnectionError('Connection failed: boom'),
        );
        expect(other.isProxyFailure, isFalse);
      });
    }

    test('an unreadable message falls back to the raw text', () async {
      final error = SshConnectionError('');

      final state = await run(connectWays['connectWithoutShell']!, error);

      expect(state.error, error.toString());
      expect(state.error, isNotEmpty);
    });

    test(
      'a failed reconnect stores the reason without the class name prefix',
      () async {
        var state = const SshState();
        // // 首次连接成功以缓存连接配置，仅让重连第 2 个客户端失败。
        final created = [
          RecordingSshClient(),
          RecordingSshClient()..connectError = SshConnectionError('boom'),
        ];
        final orchestrator = SshConnectionOrchestrator(
          getState: () => state,
          updateState: (reducer) => state = reducer(state),
          requestReconnect: () async => false,
          shouldScheduleNextAttempt: () => false,
          onLastConnected: (_) {},
          startForeground: (_, _, _) async => true,
          stopForeground: () async {},
          currentBackgroundMode: () => BackgroundMode.powerSaving,
          hasNotificationPermission: () async => true,
          clientFactory: () => created.removeAt(0),
        );
        await orchestrator.connectWithoutShell(connection, options);

        final reconnected = await orchestrator.reconnectConnection();

        expect(reconnected, isFalse);
        expect(state.connectionState, SshConnectionState.error);
        expect(state.error, lookupL10n().sshReconnectFailed('boom'));
      },
    );
  });

  group('SshConnectionOrchestrator offline reconnect', () {
    test('离线时标记为暂停且保持重连中（网络恢复后能自动继续）', () async {
      var state = const SshState(isNetworkAvailable: false);
      final orchestrator = SshConnectionOrchestrator(
        getState: () => state,
        updateState: (reducer) => state = reducer(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async => true,
        stopForeground: () async {},
        currentBackgroundMode: () => BackgroundMode.powerSaving,
        hasNotificationPermission: () async => true,
        clientFactory: RecordingSshClient.new,
      );
      final connection = Connection(
        id: 'c1',
        name: 'Server',
        host: 'target.test',
        port: 22,
        username: 'user',
        createdAt: DateTime(2025, 1, 1),
      );
      await orchestrator.connectWithoutShell(
        connection,
        SshConnectOptions(password: 'pw'),
      );

      final reconnected = await orchestrator.reconnectConnection();

      expect(reconnected, isFalse);
      expect(state.isPaused, isTrue);
      expect(state.isReconnecting, isTrue);
    });
  });

  group('SshConnectionOrchestrator reconnect options (Issue #56)', () {
    test(
      'reconnectConnection reuses the same proxy and keepalive options',
      () async {
        var state = const SshState();
        final first = RecordingSshClient();
        final second = RecordingSshClient();
        // // 第 1 次 connect 先失败，随后 reconnect 使用第 2 个客户端
        first.failNextConnect = true;
        final created = <RecordingSshClient>[first, second];

        final orchestrator = SshConnectionOrchestrator(
          getState: () => state,
          updateState: (reducer) => state = reducer(state),
          requestReconnect: () async => true,
          shouldScheduleNextAttempt: () => false,
          onLastConnected: (_) {},
          startForeground: (_, _, _) async => true,
          stopForeground: () async {},
          currentBackgroundMode: () => BackgroundMode.powerSaving,
          hasNotificationPermission: () async => true,
          clientFactory: () => created.removeAt(0),
        );

        final connection = Connection(
          id: 'c1',
          name: 'Server',
          host: 'target.test',
          port: 22,
          username: 'user',
          createdAt: DateTime(2025, 1, 1),
        );
        final proxy = SshProxyOptions(
          hops: const [
            SshProxyHop(
              host: 'hop0.test',
              port: 2222,
              username: 'j0',
              password: 'jpw',
            ),
          ],
          forwardHost: 'target.test',
          forwardPort: 22,
        );
        final options = SshConnectOptions(
          password: 'pw',
          proxy: proxy,
          keepAliveTimeoutSeconds: 25,
        );

        await orchestrator.connectWithoutShell(connection, options);
        expect(first.connects, hasLength(1));
        expect(first.connects.single.proxy, same(proxy));
        expect(first.connects.single.keepAliveTimeoutSeconds, 25);
        // // 第 1 次先失败（前提是 connectWithoutShell 即使失败也已缓存 options）

        // // 模拟触发断开检测以触发重连
        state = state.copyWith(connectionState: SshConnectionState.error);
        orchestrator.onDisconnectDetected?.call();

        final reconnected = await orchestrator.reconnectConnection();
        expect(reconnected, isTrue);
        expect(second.connects, hasLength(1));
        // // 重连也使用带相同 proxy、keepalive 覆盖值的 options
        expect(identical(second.connects.single, options), isTrue);
        expect(second.connects.single.proxy, same(proxy));
        expect(second.connects.single.keepAliveTimeoutSeconds, 25);
      },
    );
  });
}
