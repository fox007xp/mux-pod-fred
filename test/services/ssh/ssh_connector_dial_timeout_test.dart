import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_connector.dart';
import 'package:flutter_muxpod/services/ssh/ssh_models.dart';

void main() {
  test('直接连接的默认拨号超时为 10 秒', () async {
    Duration? seen;
    final connector = SshConnector(
      connectionFactory: null,
      l10n: () => null,
      setLastError: (_) {},
      socketDialer: (host, port, {timeout}) async {
        seen = timeout;
        throw const SocketException('dial failed');
      },
    );

    await expectLater(
      connector.connect(
        host: '10.0.0.1',
        port: 22,
        username: 'mi',
        options: SshConnectOptions(password: 'pw'),
        onAuthenticated: () {},
      ),
      throwsA(isA<SocketException>()),
    );

    expect(seen, const Duration(seconds: 10));
  });
}
