// P5: SshConnectionOrchestrator テスト（計画 §L4 テスト10・新規）。
// 責務: 再接続（reconnectConnection）時に 1 回目の connect と同一の
// proxy・keepalive 上書き値付き options が再使用されること。
// private フィールド _lastOptions は参照せず、fake SshClient が再接続時に
// 受け取る options の振る舞いで検証する。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/providers/ssh_state.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';

/// connect に渡された options を記録する fake SshClient。
class RecordingSshClient extends SshClient {
  final connects = <SshConnectOptions>[];
  var failNextConnect = false;

  /// null でなければ connect が毎回 throw する例外。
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

    /// クライアントの connect が [error] を throw する状態で [connect] を実行し、
    /// 更新後の状態を返す。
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

    // state.error はターミナルのエラーパネルにそのまま表示されるため、
    // 例外クラス名を付けずに格納する。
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
        // 初回は成功させて接続情報をキャッシュさせ、再接続の 2 台目だけ失敗させる。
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
        // 1 回目の connect は失敗させ、その後の reconnect で 2 台目を使う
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
        // 1 回目は失敗させる（connectWithoutShell は失敗しても options を
        // キャッシュ済みであることが再接続の前提）

        // 切断検知を擬似的に起こして再接続
        state = state.copyWith(connectionState: SshConnectionState.error);
        orchestrator.onDisconnectDetected?.call();

        final reconnected = await orchestrator.reconnectConnection();
        expect(reconnected, isTrue);
        expect(second.connects, hasLength(1));
        // 再接続でも同一の proxy・keepalive 上書き値付き options が使われる
        expect(identical(second.connects.single, options), isTrue);
        expect(second.connects.single.proxy, same(proxy));
        expect(second.connects.single.keepAliveTimeoutSeconds, 25);
      },
    );
  });
}
