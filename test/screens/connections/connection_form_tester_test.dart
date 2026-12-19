// 审计项 3 之一：连接测试的错误文本不再套第二层"连接失败：/认证失败："。
import 'package:flutter/widgets.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_tester.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_values.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_ssh_client.dart';

/// connect() 总是抛出 [error] 的 fake。
class _FailingConnectClient extends FakeSshClient {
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

void main() {
  AppLocalizations l10n() => lookupAppLocalizations(const Locale('en'));

  /// 用密码认证、直连来测试，只让 connect() 失败。
  Future<ConnectionTestResult> run(Object connectError) {
    return const ConnectionTester().run(
      sshClientFactory: () => _FailingConnectClient(connectError),
      values: const ConnectionFormValues(
        name: 'Test',
        host: 'host',
        portText: '22',
        username: 'user',
        password: 'password',
        multiplexerPath: '',
        deepLinkId: '',
        authMethod: 'password',
        proxyEnabled: false,
        proxyHops: [],
        forwardHostText: '',
        forwardPortText: '',
        keepaliveText: '',
        backend: BackendType.tmux,
      ),
      l10n: l10n(),
    );
  }

  test(
    'connection failure already wrapped by the SSH client is not wrapped again',
    () async {
      final result = await run(
        SshConnectionError(
          l10n().connTestConnectionFailed('Connection refused'),
        ),
      );

      expect(result.errorMessage, 'Connection failed: Connection refused');
    },
  );

  test(
    'authentication failure already wrapped by the SSH client is not wrapped again',
    () async {
      final result = await run(
        SshAuthenticationError(l10n().connTestAuthFailed('Permission denied')),
      );

      expect(result.errorMessage, 'Authentication failed: Permission denied');
    },
  );

  test('an unwrapped message is shown as is', () async {
    // 例如 SshClient.connect 的校验错误，这类消息抛出时没有包装过。
    final result = await run(SshConnectionError('Host is required'));

    expect(result.errorMessage, 'Host is required');
  });
}
