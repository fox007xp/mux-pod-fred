// 直连路径的握手 / 认证静默点防御：TCP 已通但对端不回任何数据时，
// connect() 必须在握手超时后失败，而不是无限等待 authenticated。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

void main() {
  test('对端接受 TCP 后保持沉默：握手超时后 connect 抛错而不是挂住', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final accepted = <Socket>[];
    server.listen(accepted.add);
    addTearDown(() async {
      for (final socket in accepted) {
        socket.destroy();
      }
      await server.close();
    });

    final client = SshClient();
    final stopwatch = Stopwatch()..start();

    await expectLater(
      client.connect(
        host: '127.0.0.1',
        port: server.port,
        username: 'user',
        options: SshConnectOptions(password: 'pw', timeout: 1),
      ),
      throwsA(isA<SshConnectionError>()),
    );

    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 10)));
    expect(client.state, SshConnectionState.error);
  });
}
