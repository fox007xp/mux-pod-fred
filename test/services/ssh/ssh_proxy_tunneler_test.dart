// P5：SshProxyTunneler 测试（计划 §L4 测试 3，使用注入点 MR-6）。
// (a) 单跳 forwardTarget (b) 2 跳串联 (c) 失败包装 (d) 拒绝主机密钥 H1
// (e)(f) MR-1 逐跳超时 (g) MR-2 失败时从后往前 close
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_models.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_tunneler.dart';

import 'helpers/ssh_client_fakes.dart' show FakeSocket;
import 'helpers/ssh_proxy_fakes.dart';

void main() {
  group('SshProxyTunneler', () {
    final fingerprint = Uint8List.fromList(utf8.encode('SHA256:test'));

    SshProxyOptions proxy({
      int hopCount = 1,
      String forwardHost = 'target.test',
      int forwardPort = 22,
    }) {
      return SshProxyOptions(
        hops: List.generate(
          hopCount,
          (i) => SshProxyHop(host: 'hop$i.test', username: 'u$i'),
        ),
        forwardHost: forwardHost,
        forwardPort: forwardPort,
      );
    }

    /// 按 dartssh2 语义模拟各 hop 行为的 factory。
    ///
    /// 立即调用 onVerifyHostKey（相当于传输层主机密钥验证），
    /// 接受则完成 authenticated，拒绝则以 SSHAuthAbortError 失败。
    SshProxyHopClientFactory autoAuthFactory(
      List<FakeProxyHopClient> clients, {
      bool accept = true,
    }) {
      return (
        socket,
        hop, {
        required Duration? handshakeTimeout,
        required void Function() onAuthenticated,
        required Future<bool> Function(String type, Uint8List fingerprint)
        onVerifyHostKey,
      }) async {
        final client = FakeProxyHopClient();
        clients.add(client);
        final accepted = await onVerifyHostKey('ssh-ed25519', fingerprint);
        if (accepted && accept) {
          client.completeAuthentication();
        } else {
          client.failAuthentication(
            SSHAuthAbortError('Hostkey verification failed'),
          );
        }
        return client;
      };
    }

    SshProxyTunneler tunneler({
      SshProxySocketDialer? socketDialer,
      SshProxyHopClientFactory? hopClientFactory,
    }) {
      return SshProxyTunneler(
        l10n: () => null,
        socketDialer:
            socketDialer ?? (host, port, {timeout}) async => FakeSocket(),
        hopClientFactory: hopClientFactory ?? buildHopClient,
      );
    }

    test('(a) 单跳：forwardTarget 传给 forwardLocal', () async {
      final clients = <FakeProxyHopClient>[];
      final tun = tunneler(hopClientFactory: autoAuthFactory(clients));

      final result = await tun.tunnel(
        proxy: proxy(forwardHost: '10.0.0.5', forwardPort: 2222),
        options: SshConnectOptions(password: 'pw', timeout: 5),
        onVerifyHostKey: (hop, type, fp) async => true,
      );

      expect(clients, hasLength(1));
      expect(clients.single.forwarded, [(host: '10.0.0.5', port: 2222)]);
      // forwardLocal 的返回值（SSHForwardChannel 已实现 SSHSocket）
      expect(result.socket, same(clients.single.lastChannel));
      expect(result.jumpClients, [clients.single]);
    });

    test('(b) 2 跳：按链路顺序串联', () async {
      final clients = <FakeProxyHopClient>[];
      final tun = tunneler(hopClientFactory: autoAuthFactory(clients));

      final result = await tun.tunnel(
        proxy: proxy(hopCount: 2, forwardHost: 'target.test'),
        options: SshConnectOptions(password: 'pw', timeout: 5),
        onVerifyHostKey: (hop, type, fp) async => true,
      );

      expect(clients, hasLength(2));
      // hop0 转发到 hop1，hop1 转发到 target
      expect(clients[0].forwarded, [(host: 'hop1.test', port: 22)]);
      expect(clients[1].forwarded, [(host: 'target.test', port: 22)]);
      expect(result.jumpClients, [clients[0], clients[1]]);
    });

    test('(c-1) 拨号失败包装为带 hop 坐标的异常', () async {
      final tun = tunneler(
        socketDialer: (host, port, {timeout}) async =>
            throw const SocketException('unreachable'),
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Failed to connect to jump host hop0.test:22: '
                    'SocketException: unreachable',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0)
              .having((e) => e.hopHost, 'hopHost', 'hop0.test')
              .having((e) => e.hopPort, 'hopPort', 22),
        ),
      );
    });

    test('(c-2) hop 认证失败不原样 rethrow SSHAuthFailError', () async {
      final clients = <FakeProxyHopClient>[];
      final tun = tunneler(
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              final client = FakeProxyHopClient();
              clients.add(client);
              client.failAuthentication(SSHAuthFailError('password rejected'));
              return client;
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Authentication to jump host hop0.test:22 failed',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0),
        ),
      );
      expect(clients.single.closed, isTrue);
    });

    test('(c-3) forwardLocal 失败包装为带 hop 坐标的异常', () async {
      final clients = <FakeProxyHopClient>[];
      final factory = autoAuthFactory(clients);
      // 仅让 forwardLocal 失败
      final tun = tunneler(
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              final client =
                  await factory(
                        socket,
                        hop,
                        handshakeTimeout: handshakeTimeout,
                        onAuthenticated: onAuthenticated,
                        onVerifyHostKey: onVerifyHostKey,
                      )
                      as FakeProxyHopClient;
              client.forwardError = SSHChannelOpenError(
                1,
                'administratively prohibited',
              );
              return client;
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(forwardHost: 'target.test', forwardPort: 22),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Could not reach target.test:22 via the jump host',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0),
        ),
      );
      expect(clients.single.closed, isTrue);
    });

    test('(c-4) 未分类异常（hopClientFactory 抛异常）包装为带 hop 坐标的异常', () async {
      final tun = tunneler(
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              throw Exception('handshake setup failed');
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Unexpected error while connecting through jump host '
                    'hop0.test:22: Exception: handshake setup failed',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0)
              .having((e) => e.hopHost, 'hopHost', 'hop0.test')
              .having((e) => e.hopPort, 'hopPort', 22),
        ),
      );
    });

    test('(c-5) hop[1] 的未分类异常（非主机密钥拒绝的 SSHAuthAbortError）包装为 '
        '带 hop[1] 坐标的异常', () async {
      final clients = <FakeProxyHopClient>[];
      var hopCount = 0;
      final tun = tunneler(
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              final index = hopCount++;
              final client = FakeProxyHopClient();
              clients.add(client);
              // 两个 hop 的 onVerifyHostKey 均接受（保持 hostKeyRejected=false）
              await onVerifyHostKey('ssh-ed25519', fingerprint);
              if (index == 0) {
                client.completeAuthentication();
              } else {
                client.failAuthentication(
                  SSHAuthAbortError('Connection closed before authentication'),
                );
              }
              return client;
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(hopCount: 2),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Unexpected error while connecting through jump host '
                    'hop1.test:22: SSHAuthAbortError'
                    '(Connection closed before authentication)',
              )
              .having((e) => e.hopIndex, 'hopIndex', 1)
              .having((e) => e.hopHost, 'hopHost', 'hop1.test')
              .having((e) => e.hopPort, 'hopPort', 22),
        ),
      );
      expect(clients[0].closed, isTrue);
      expect(clients[1].closed, isTrue);
    });

    test('(d) 拒绝主机密钥转换为带 hop 坐标的消息（H1）', () async {
      final clients = <FakeProxyHopClient>[];
      final tun = tunneler(
        hopClientFactory: autoAuthFactory(clients, accept: false),
      );

      // facade 会把 SshProxyConnectionError 的 message 写入 lastError，
      // 因此该 message 就是「经过 facade 后的最终展示消息」
      await expectLater(
        tun.tunnel(
          proxy: proxy(),
          options: SshConnectOptions(
            password: 'pw',
            timeout: 5,
            acceptNewHostKeys: false,
          ),
          onVerifyHostKey: (hop, type, fp) async => false,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Host key verification for jump host hop0.test:22 failed',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0)
              .having((e) => e.hopHost, 'hopHost', 'hop0.test'),
        ),
      );
      expect(clients.single.closed, isTrue);
    });

    test('(e) MR-1：认证未完成的 hop 超时并关闭', () async {
      final clients = <FakeProxyHopClient>[];

      await expectLater(
        SshProxyTunneler(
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
                // 仅做主机密钥验证，不让认证完成
                await onVerifyHostKey('ssh-ed25519', fingerprint);
                final client = FakeProxyHopClient();
                clients.clear();
                clients.add(client);
                return client;
              },
        ).tunnel(
          proxy: proxy(),
          options: SshConnectOptions(password: 'pw', timeout: 1),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Timed out connecting to jump host hop0.test:22',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0),
        ),
      );
      expect(clients.single.closed, isTrue);
    });

    test('(f) MR-1：forwardLocal 未完成的 hop 超时并关闭', () async {
      final clients = <FakeProxyHopClient>[];
      final factory = autoAuthFactory(clients);
      final tun = tunneler(
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              final client =
                  await factory(
                        socket,
                        hop,
                        handshakeTimeout: handshakeTimeout,
                        onAuthenticated: onAuthenticated,
                        onVerifyHostKey: onVerifyHostKey,
                      )
                      as FakeProxyHopClient;
              client.forwardNeverCompletes = true;
              return client;
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(),
          options: SshConnectOptions(password: 'pw', timeout: 1),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(
          isA<SshProxyConnectionError>()
              .having(
                (e) => e.message,
                'message',
                'Timed out connecting to jump host hop0.test:22',
              )
              .having((e) => e.hopIndex, 'hopIndex', 0),
        ),
      );
      expect(clients.single.closed, isTrue);
    });

    test('(g) MR-2：hop[1] 失败时从后往前关闭 hop[0]', () async {
      final clients = <FakeProxyHopClient>[];
      final sockets = <FakeSocket>[];
      var hopCount = 0;
      final tun = tunneler(
        socketDialer: (host, port, {timeout}) async {
          final socket = FakeSocket();
          sockets.add(socket);
          return socket;
        },
        hopClientFactory:
            (
              socket,
              hop, {
              required handshakeTimeout,
              required onAuthenticated,
              required onVerifyHostKey,
            }) async {
              final index = hopCount++;
              final client = FakeProxyHopClient();
              clients.add(client);
              if (index == 0) {
                // hop[0] 正常完成认证
                await onVerifyHostKey('ssh-ed25519', fingerprint);
                client.completeAuthentication();
              } else {
                // hop[1] 认证失败
                client.failAuthentication(SSHAuthFailError('denied'));
              }
              return client;
            },
      );

      await expectLater(
        tun.tunnel(
          proxy: proxy(hopCount: 2),
          options: SshConnectOptions(password: 'pw', timeout: 5),
          onVerifyHostKey: (hop, type, fp) async => true,
        ),
        throwsA(isA<SshProxyConnectionError>()),
      );

      expect(clients[0].closed, isTrue, reason: 'hop[0] 也被关闭');
      expect(sockets[0].closed, isTrue, reason: 'hop[0] 的 socket 也被关闭');
      expect(clients[1].closed, isTrue);
    });
  });
}
