import 'dart:convert';

import 'dart:typed_data';
import 'dart:ui' show Locale;

import 'package:dartssh2/dartssh2.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/ssh/ssh_connector.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_tunneler.dart';
import 'helpers/ssh_client_fakes.dart' show FakeRawSshClient, FakeSocket;
import 'helpers/ssh_proxy_fakes.dart';

/// 注入 SshClient / SshConnector 的连接 factory 的类型。
typedef _ConnectionFactory =
    Future<({SSHSocket socket, SSHClient client})> Function(
      String host,
      int port,
      String username,
      SshConnectOptions options,
      void Function() onAuthenticated,
      Future<bool> Function(String type, Uint8List fingerprint) onVerifyHostKey,
    );

/// 主机密钥校验被拒时，照 dartssh2 2.22.5 的实际行为抛错的连接 factory。
///
/// dartssh2 在 onVerifyHostKey 返回 false 后关闭传输层
/// （ssh_transport.dart 的 `closeWithError(SSHHostkeyError(...))`），
/// `authenticated` 以 SSHAuthAbortError 结束，而不是 SSHAuthFailError。
_ConnectionFactory _rejectingHostKeyFactory(String fingerprint) {
  final bytes = Uint8List.fromList(utf8.encode(fingerprint));
  return (host, port, username, options, onAuthenticated, verify) async {
    final accepted = await verify('ssh-ed25519', bytes);
    if (!accepted) {
      throw SSHAuthAbortError(
        'Connection closed before authentication',
        SSHHostkeyError('Hostkey verification failed'),
      );
    }
    final raw = FakeRawSshClient();
    onAuthenticated();
    raw.authentication.complete();
    return (socket: FakeSocket(), client: raw);
  };
}

void main() {
  group('SshClient lifecycle contracts', () {
    setUp(() => SecureStorageService.setTestValues({}));
    tearDown(() => SecureStorageService.setTestValues(null));

    test(
      'SSH-LIFE-017: host-key callback implements TOFU and rejects changes',
      () async {
        // dartssh2 2.18.0+ 传入 OpenSSH 格式 "SHA256:<base64>" 的 UTF-8 字节
        var fingerprint = Uint8List.fromList(
          utf8.encode('SHA256:testfingerprint123'),
        );
        Future<({SSHSocket socket, SSHClient client})> factory(
          String host,
          int port,
          String username,
          SshConnectOptions options,
          void Function() onAuthenticated,
          Future<bool> Function(String, Uint8List) verify,
        ) async {
          final accepted = await verify('ssh-ed25519', fingerprint);
          if (!accepted) throw SSHAuthFailError('host key rejected');
          final raw = FakeRawSshClient();
          onAuthenticated();
          raw.authentication.complete();
          return (socket: FakeSocket(), client: raw);
        }

        final first = SshClient(connectionFactory: factory);
        await first.connect(
          host: 'example.test',
          port: 2222,
          username: 'user',
          options: SshConnectOptions(password: 'pw'),
          lightweight: true,
        );
        expect(
          await SecureStorageService().getHostKeyFingerprint(
            'example.test',
            2222,
            'ssh-ed25519',
          ),
          'SHA256:testfingerprint123',
        );
        await first.disconnect();

        fingerprint = Uint8List.fromList(
          utf8.encode('SHA256:changedfingerprint456'),
        );
        final changed = SshClient(connectionFactory: factory);
        await expectLater(
          changed.connect(
            host: 'example.test',
            port: 2222,
            username: 'user',
            options: SshConnectOptions(password: 'pw'),
            lightweight: true,
          ),
          throwsA(isA<SshAuthenticationError>()),
        );
        expect(changed.lastError, contains('Authentication failed'));
      },
    );

    test('审计项 3 之二：主机密钥变更时 connector 记下变更并写入本地化提示', () async {
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': 'SHA256:testfingerprint123',
      });
      final l10n = lookupAppLocalizations(const Locale('en'));
      String? lastError;
      final connector = SshConnector(
        connectionFactory: _rejectingHostKeyFactory(
          'SHA256:changedfingerprint456',
        ),
        l10n: () => l10n,
        setLastError: (value) => lastError = value,
      );

      await expectLater(
        connector.connect(
          host: 'example.test',
          port: 2222,
          username: 'user',
          options: SshConnectOptions(password: 'pw'),
          onAuthenticated: () {},
        ),
        throwsA(isA<SSHAuthAbortError>()),
      );

      expect(connector.hostKeyChanged, isTrue);
      expect(lastError, l10n.sshHostKeyChanged);
    });

    test('审计项 3 之二：主机密钥与已保存的一致时不记变更', () async {
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': 'SHA256:testfingerprint123',
      });
      final connector = SshConnector(
        connectionFactory: _rejectingHostKeyFactory(
          'SHA256:testfingerprint123',
        ),
        l10n: () => null,
        setLastError: (_) {},
      );

      await connector.connect(
        host: 'example.test',
        port: 2222,
        username: 'user',
        options: SshConnectOptions(password: 'pw'),
        onAuthenticated: () {},
      );

      expect(connector.hostKeyChanged, isFalse);
    });

    test('审计项 3 之二：主机密钥变更的提示原样抛出，不套"连接失败："', () async {
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': 'SHA256:testfingerprint123',
      });
      final l10n = lookupAppLocalizations(const Locale('en'));
      final client = SshClient(
        connectionFactory: _rejectingHostKeyFactory(
          'SHA256:changedfingerprint456',
        ),
      );

      await expectLater(
        client.connect(
          host: 'example.test',
          port: 2222,
          username: 'user',
          options: SshConnectOptions(password: 'pw'),
          lightweight: true,
          l10n: l10n,
        ),
        throwsA(
          isA<SshHostKeyChangedError>().having(
            (e) => e.message,
            'message',
            l10n.sshHostKeyChanged,
          ),
        ),
      );
      expect(client.lastError, l10n.sshHostKeyChanged);
    });

    test('审计项 3 之二：没有 l10n 时主机密钥变更提示回退到英文文案', () async {
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': 'SHA256:testfingerprint123',
      });
      final client = SshClient(
        connectionFactory: _rejectingHostKeyFactory(
          'SHA256:changedfingerprint456',
        ),
      );

      await expectLater(
        client.connect(
          host: 'example.test',
          port: 2222,
          username: 'user',
          options: SshConnectOptions(password: 'pw'),
          lightweight: true,
        ),
        throwsA(isA<SshHostKeyChangedError>()),
      );
      expect(
        client.lastError,
        lookupAppLocalizations(const Locale('en')).sshHostKeyChanged,
      );
    });

    test('SSH-LIFE-017b：旧格式（MD5 hex）保存值在认证成功后迁移为 SHA256 格式', () async {
      // 预置旧版 dartssh2（<= 2.17）保存的 MD5 hex 格式值
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': '66:5d:56:0b:41:6a:22:c5',
      });
      final fingerprint = Uint8List.fromList(
        utf8.encode('SHA256:newformatvalue789'),
      );
      Future<({SSHSocket socket, SSHClient client})> factory(
        String host,
        int port,
        String username,
        SshConnectOptions options,
        void Function() onAuthenticated,
        Future<bool> Function(String, Uint8List) verify,
      ) async {
        final accepted = await verify('ssh-ed25519', fingerprint);
        if (!accepted) throw SSHAuthFailError('host key rejected');
        final raw = FakeRawSshClient();
        onAuthenticated();
        raw.authentication.complete();
        return (socket: FakeSocket(), client: raw);
      }

      final client = SshClient(connectionFactory: factory);
      await client.connect(
        host: 'example.test',
        port: 2222,
        username: 'user',
        options: SshConnectOptions(password: 'pw'),
        lightweight: true,
      );
      expect(client.isConnected, isTrue);
      // 验证认证成功后已更新为规范格式
      expect(
        await SecureStorageService().getHostKeyFingerprint(
          'example.test',
          2222,
          'ssh-ed25519',
        ),
        'SHA256:newformatvalue789',
      );
      await client.disconnect();
    });

    test('SSH-LIFE-017c：旧格式保存值在认证失败时不更新', () async {
      SecureStorageService.setTestValues({
        'hostkey_example.test_2222_ssh-ed25519': '66:5d:56:0b:41:6a:22:c5',
      });
      final fingerprint = Uint8List.fromList(
        utf8.encode('SHA256:newformatvalue789'),
      );
      Future<({SSHSocket socket, SSHClient client})> factory(
        String host,
        int port,
        String username,
        SshConnectOptions options,
        void Function() onAuthenticated,
        Future<bool> Function(String, Uint8List) verify,
      ) async {
        final accepted = await verify('ssh-ed25519', fingerprint);
        if (!accepted) throw SSHAuthFailError('host key rejected');
        // 认证失败场景：主机密钥校验通过，但用户认证失败
        throw SSHAuthFailError('auth failed');
      }

      final client = SshClient(connectionFactory: factory);
      await expectLater(
        client.connect(
          host: 'example.test',
          port: 2222,
          username: 'user',
          options: SshConnectOptions(password: 'pw'),
          lightweight: true,
        ),
        throwsA(isA<SshAuthenticationError>()),
      );
      // 认证失败时不更新已保存的指纹（保持旧格式不变）
      expect(
        await SecureStorageService().getHostKeyFingerprint(
          'example.test',
          2222,
          'ssh-ed25519',
        ),
        '66:5d:56:0b:41:6a:22:c5',
      );
    });

    test('SSH-LIFE-017d：多条旧格式迁移暂存项（jump 2 跳）同时生效（List 存储）', () async {
      // 预置 jump hop0 和 hop1 均按旧格式（MD5 hex）保存的状态
      SecureStorageService.setTestValues({
        'hostkey_hop0.test_2222_ssh-ed25519': '66:5d:56:0b:41:6a:22:c5',
        'hostkey_hop1.test_2200_ssh-ed25519': 'aa:bb:cc:dd:ee:ff:00:11',
      });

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
              final client = FakeProxyHopClient();
              // 调用按跳点坐标接线的校验回调（相当于真实握手过程）
              await onVerifyHostKey(
                'ssh-ed25519',
                Uint8List.fromList(utf8.encode('SHA256:newformat-${hop.host}')),
              );
              client.completeAuthentication();
              return client;
            },
      );
      final connector = SshConnector(
        connectionFactory: null,
        l10n: () => null,
        setLastError: (_) {},
        tunneler: tunneler,
      );

      final result = await connector.connect(
        host: 'target.test',
        port: 22,
        username: 'user',
        options: SshConnectOptions(
          password: 'pw',
          timeout: 5,
          proxy: SshProxyOptions(
            hops: const [
              SshProxyHop(host: 'hop0.test', port: 2222, username: 'j0'),
              SshProxyHop(host: 'hop1.test', port: 2200, username: 'j1'),
            ],
            forwardHost: 'target.test',
            forwardPort: 22,
          ),
        ),
        onAuthenticated: () {},
      );
      expect(result.jumpClients, hasLength(2));

      // 门面在 target 认证成功后调用 applyPendingMigrationOnAuthenticated，
      // 两条待迁移记录都被保存为规范格式
      await connector.applyPendingMigrationOnAuthenticated();
      expect(
        await SecureStorageService().getHostKeyFingerprint(
          'hop0.test',
          2222,
          'ssh-ed25519',
        ),
        'SHA256:newformat-hop0.test',
      );
      expect(
        await SecureStorageService().getHostKeyFingerprint(
          'hop1.test',
          2200,
          'ssh-ed25519',
        ),
        'SHA256:newformat-hop1.test',
      );
    });
  });
}
