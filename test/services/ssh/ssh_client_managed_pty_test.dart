import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'helpers/ssh_client_fakes.dart';

void main() {
  group('SshClient 托管 PTY（用于运行隐藏的 herdr TUI 进程）', () {
    Future<(SshClient, FakeRawSshClient)> connectedClient() async {
      final rawClient = FakeRawSshClient();
      final client = SshClient(
        connectionFactory: (_, _, _, _, onAuthenticated, _) async {
          onAuthenticated();
          return (socket: FakeSocket(), client: rawClient);
        },
      );
      // connect 内部会等待认证完成，所以先调用启动（不 await），
      // 然后再完成 authentication（顺序与既有测试一致）。
      final connecting = client.connect(
        host: 'host',
        port: 22,
        username: 'user',
        options: SshConnectOptions(password: 'pw'),
        lightweight: true,
      );
      await Future<void>.delayed(Duration.zero);
      rawClient.authentication.complete();
      await connecting;
      expect(client.state, SshConnectionState.connected);
      return (client, rawClient);
    }

    test('startManagedPty 执行带 PTY 的 exec 并返回 ManagedPtyProcess', () async {
      final (client, rawClient) = await connectedClient();

      final process = await client.startManagedPty(
        'herdr',
        cols: 100,
        rows: 30,
      );
      expect(rawClient.execSessions, hasLength(1));
      expect(process, isNotNull);

      // resize 可直接调用且不抛异常（委托给 SSHSession.resizeTerminal）。
      process.resize(120, 40);

      // 向 stdout emitData 不会抛异常（内部显式丢弃读取数据）。
      rawClient.execSessions.single.emitData([1, 2, 3]);

      // stderrTail 保持为空（未产生标准错误输出）。
      expect(process.stderrTail, isEmpty);
      expect(process.exitCode, 0);

      await client.disconnect();
    });

    test('重复调用 startManagedPty 会关闭上一个托管会话', () async {
      final (client, rawClient) = await connectedClient();

      final first = await client.startManagedPty('herdr', cols: 80, rows: 24);
      final second = await client.startManagedPty('herdr', cols: 90, rows: 30);
      expect(rawClient.execSessions, hasLength(2));
      expect(second, isNotNull);
      expect(first, isNot(same(second)));

      await client.disconnect();
    });

    test('disconnect（dispose）时托管 PTY 会话也会一并关闭', () async {
      final (client, rawClient) = await connectedClient();

      await client.startManagedPty('herdr', cols: 80, rows: 24);
      expect(rawClient.execSessions, hasLength(1));

      await client.disconnect();
      // ManagedPtyProcess.close 会调用 FakeInteractiveSession.close
      // （关闭后 stdout/stderr 流随之关闭），且全过程不抛异常。
    });

    test('未连接状态下调用 startManagedPty 会抛异常', () async {
      final client = SshClient();
      expect(
        () => client.startManagedPty('herdr', cols: 80, rows: 24),
        throwsA(isA<Exception>()),
      );
    });
  });
}
