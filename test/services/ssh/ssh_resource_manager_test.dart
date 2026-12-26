// P5: SshResourceManager 测试（计划 §L4 测试6）。
// attachJumpClients → disposeAll 的 close 顺序、attach 在等待认证之前执行，
// target 认证失败时也会关闭 jump（M5）、facade 对 SshProxyConnectionError
// 的 pass-through（测试3(d) 的 facade 侧断言）。
import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_tunneler.dart';
import 'package:flutter_muxpod/services/ssh/ssh_resource_manager.dart';

import 'helpers/ssh_client_fakes.dart' show FakeRawSshClient, FakeSocket;
import 'helpers/ssh_proxy_fakes.dart';

/// 记录 close 顺序的 target client。
class LoggedRawClient extends FakeRawSshClient {
  LoggedRawClient(this.log, this.name);

  final List<String> log;
  final String name;

  @override
  void close() {
    log.add(name);
    super.close();
  }
}

/// 记录 close 顺序的 hop client。
class LoggedHopClient extends FakeProxyHopClient {
  LoggedHopClient(this.log, this.name);

  final List<String> log;
  final String name;

  @override
  void close() {
    log.add(name);
    super.close();
  }
}

/// 传输层立即失效的转发通道（用于复现 target 认证失败）。
class BrokenForwardChannel implements SSHForwardChannel {
  final _sink = StreamController<List<int>>();
  bool closed = false;

  @override
  Stream<Uint8List> get stream => Stream<Uint8List>.error(StateError('broken'));

  @override
  StreamSink<List<int>> get sink => _sink.sink;

  @override
  Future<void> get done => Future<void>.value();

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  void destroy() {
    closed = true;
  }

  @override
  Future<void> flush() async {}
}

/// forwardLocal 返回损坏通道的 hop client（用于复现 target 认证失败）。
class BrokenForwardHopClient extends FakeProxyHopClient {
  final brokenChannel = BrokenForwardChannel();

  @override
  Future<SSHForwardChannel> forwardLocal(
    String remoteHost,
    int remotePort, {
    String localHost = 'localhost',
    int localPort = 0,
  }) async {
    forwarded.add((host: remoteHost, port: remotePort));
    return brokenChannel;
  }
}

/// 总是抛出带 hop 坐标错误的 fake tunneler。
class ThrowingTunneler extends SshProxyTunneler {
  ThrowingTunneler() : super(l10n: () => null);

  @override
  Future<({SSHSocket socket, List<SSHClient> jumpClients})> tunnel({
    required SshProxyOptions proxy,
    required SshConnectOptions options,
    required SshProxyHopVerifier onVerifyHostKey,
  }) async {
    throw SshProxyConnectionError(
      'Host key verification for jump host hop0.test:2222 failed',
      null,
      0,
      'hop0.test',
      2222,
    );
  }
}

SshProxyOptions oneHopProxy() => SshProxyOptions(
  hops: const [
    SshProxyHop(host: 'hop0.test', port: 2222, username: 'j0', password: 'jpw'),
  ],
  forwardHost: 'target.test',
  forwardPort: 22,
);

void main() {
  group('SshResourceManager', () {
    test('attachJumpClients registers chain-ordered clients', () {
      final manager = SshResourceManager();
      final hop0 = FakeProxyHopClient();
      final hop1 = FakeProxyHopClient();

      manager.attachJumpClients([hop0, hop1]);

      expect(manager.jumpClients, [hop0, hop1]);
    });

    test('disposeAll closes target, socket, then jumps in reverse', () async {
      final log = <String>[];
      final manager = SshResourceManager();
      final target = LoggedRawClient(log, 'target');
      final socket = FakeSocket();
      final jump0 = LoggedHopClient(log, 'jump0');
      final jump1 = LoggedHopClient(log, 'jump1');

      manager.attachConnection(socket: socket, client: target);
      manager.attachJumpClients([jump0, jump1]);
      await manager.disposeAll();

      expect(log, ['target', 'jump1', 'jump0'], reason: '从后往前 close（MR-2）');
      expect(socket.closed, isTrue);
      expect(jump0.closed, isTrue);
      expect(jump1.closed, isTrue);
      expect(manager.jumpClients, isEmpty);
    });

    test(
      'M5: attach is before auth wait — target auth failure still closes jumps',
      () async {
        final hopClients = <BrokenForwardHopClient>[];
        final tunneler = SshProxyTunneler(
          l10n: () => null,
          socketDialer: (host, port, {timeout}) async => FakeSocket(),
          hopClientFactory:
              (
                socket,
                hop, {
                required handshakeTimeout,
                required onAuthenticated,
                required onVerifyHostKey,
              }) async {
                final client = BrokenForwardHopClient();
                hopClients.add(client);
                client.completeAuthentication();
                return client;
              },
        );
        final client = SshClient(proxyTunneler: tunneler);

        // target 的转发通道立即失效 → target 认证失败
        // （SSHAuthAbortError 会被 facade 现有的 catch 包装成 SshConnectionError。
        // 类型分支保持既有行为、这里验证的是资源清理）
        await expectLater(
          client.connect(
            host: 'target.test',
            port: 22,
            username: 'user',
            options: SshConnectOptions(password: 'pw', proxy: oneHopProxy()),
          ),
          throwsA(isA<SshConnectionError>()),
        );

        // 因为 attachJumpClients 在等待认证之前就已执行，
        // _cleanup → disposeAll 才能关闭 jump
        expect(hopClients, hasLength(1));
        expect(hopClients.single.closed, isTrue);
        // keepalive 解析也已在等待认证之前应用（1 hop 自动 = 10 + 5）
        expect(client.keepAliveProbeTimeoutSeconds, 15);
        await client.dispose();
      },
    );

    test('facade 透传 SshProxyConnectionError 带 hop 坐标的消息', () async {
      final client = SshClient(proxyTunneler: ThrowingTunneler());

      await expectLater(
        client.connect(
          host: 'target.test',
          port: 22,
          username: 'user',
          options: SshConnectOptions(password: 'pw', proxy: oneHopProxy()),
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Host key verification for jump host hop0.test:2222 failed',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0)
              .having((e) => e.hopHost, 'hopHost', 'hop0.test')
              .having((e) => e.hopPort, 'hopPort', 2222),
        ),
      );

      // wrap 之前的消息进入 lastError（最终显示消息、H1）
      expect(
        client.lastError,
        'Host key verification for jump host hop0.test:2222 failed',
      );
      await client.dispose();
    });
  });
}
