// 对端无响应（NAT 超时 / 后台冻结后的静默丢包）时，ephemeral 执行必须按
// timeout 失败并释放 exec 锁；否则 keep-alive probe、轮询、回到前台的探活
// 都会永久挂住，自动重连永远不会启动。
import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_command_executor.dart';

/// execute（即打开通道）永远不返回的底层模拟客户端。
class _SilentClient implements SSHClient {
  int executeCalls = 0;

  @override
  Future<SSHSession> execute(
    String command, {
    SSHPtyConfig? pty,
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) {
    executeCalls++;
    return Completer<SSHSession>().future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('通道打开一直不返回时按超时失败处理，并释放 exec 执行锁', () async {
    final raw = _SilentClient();
    final executor = SshCommandExecutor(
      l10n: () => null,
      isConnected: () => true,
      client: () => raw,
      pollingShell: () => null,
      restartPollingShell: () async {},
    );
    const request = CommandRequest(
      command: 'echo ping',
      transport: CommandTransportPreference.ephemeralOnly,
      timeout: Duration(milliseconds: 100),
    );

    final stopwatch = Stopwatch()..start();
    await expectLater(
      executor.execute(request),
      throwsA(isA<SshConnectionError>()),
    );
    // 若锁没释放，第二次执行就会永久卡在等待锁上。
    await expectLater(
      executor.execute(request),
      throwsA(isA<SshConnectionError>()),
    );

    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(raw.executeCalls, 2);
  });
}
