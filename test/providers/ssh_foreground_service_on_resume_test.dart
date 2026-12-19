// R48：用户按"未授予通知权限"的提示去系统设置授权后回到应用。连接还在，但前台
// 服务只在全新连接时启动（自动重连也不启动），所以回到前台时要补启动一次。
// 这里不碰真实的平台通道：前台服务的启动和权限查询都由注入的替身记录。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../helpers/fake_ssh_client.dart';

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

/// verifyConnection 直接当作成功的 fake。
class _AliveClient extends FakeSshClient {
  @override
  Future<bool> verifyConnection() async => true;
}

/// 指定状态的 notifier，记录回到前台时补启动前台服务的次数。
class _ResumeNotifier extends SshNotifier {
  _ResumeNotifier(this.initial);

  final SshState initial;
  int ensureCalls = 0;

  @override
  SshState build() => initial;

  @override
  SshClient? get client => _AliveClient();

  @override
  Future<void> ensureForegroundService() async {
    ensureCalls++;
  }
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

  group('SshConnectionOrchestrator.ensureForegroundService', () {
    /// 通知权限可调的 orchestrator；[failAfterConnect] 让连接之后的启动或权限
    /// 查询抛异常。
    ({
      SshConnectionOrchestrator orchestrator,
      SshState Function() state,
      int Function() starts,
      void Function() failAfterConnect,
    })
    create({required bool permissionGranted}) {
      var state = const SshState();
      var starts = 0;
      var failAfterConnect = false;
      final orchestrator = SshConnectionOrchestrator(
        getState: () => state,
        updateState: (reducer) => state = reducer(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async {
          starts++;
          if (failAfterConnect) throw StateError('start failed');
          return true;
        },
        stopForeground: () async {},
        currentBackgroundMode: () => BackgroundMode.connection,
        hasNotificationPermission: () async {
          if (failAfterConnect) throw StateError('query failed');
          return permissionGranted;
        },
        clientFactory: _ConnectOkClient.new,
      );
      return (
        orchestrator: orchestrator,
        state: () => state,
        starts: () => starts,
        failAfterConnect: () => failAfterConnect = true,
      );
    }

    test('connected and granted: starts the foreground service once', () async {
      final h = create(permissionGranted: true);
      await h.orchestrator.connectWithoutShell(connection, options);
      // 全新连接时已经启动过一次
      expect(h.starts(), 1);

      await h.orchestrator.ensureForegroundService();

      expect(h.starts(), 2);
    });

    test('permission not granted: does not start it', () async {
      final h = create(permissionGranted: false);
      await h.orchestrator.connectWithoutShell(connection, options);

      await h.orchestrator.ensureForegroundService();

      // 只有全新连接时的那一次
      expect(h.starts(), 1);
    });

    test('not connected: does not start it', () async {
      final h = create(permissionGranted: true);

      await h.orchestrator.ensureForegroundService();

      expect(h.starts(), 0);
    });

    // 回到前台的其他逻辑不能被补启动影响：失败只保持现状。
    test('a failing start or permission query is swallowed', () async {
      final h = create(permissionGranted: true);
      await h.orchestrator.connectWithoutShell(connection, options);
      h.failAfterConnect();

      await h.orchestrator.ensureForegroundService();

      expect(h.state().connectionState, SshConnectionState.connected);
      expect(h.state().error, isNull);
    });
  });

  group('SshNotifier.verifyOrReconnect', () {
    /// 用 [initial] 状态的 notifier 模拟一次回到前台，返回补启动的次数。
    Future<int> resume(SshState initial) async {
      final container = ProviderContainer(
        overrides: [sshProvider.overrideWith(() => _ResumeNotifier(initial))],
      );
      addTearDown(container.dispose);
      await container.read(sshProvider.notifier).verifyOrReconnect();
      return (container.read(sshProvider.notifier) as _ResumeNotifier)
          .ensureCalls;
    }

    test('a connected session asks for the foreground service', () async {
      final calls = await resume(
        const SshState(connectionState: SshConnectionState.connected),
      );

      expect(calls, 1);
    });

    // 连接中、重连中都不是"已经连接"，不补启动。
    test('an in-flight connection does not ask for it', () async {
      for (final initial in [
        const SshState(connectionState: SshConnectionState.connecting),
        const SshState(isReconnecting: true),
      ]) {
        expect(await resume(initial), 0, reason: '$initial');
      }
    });
  });
}
