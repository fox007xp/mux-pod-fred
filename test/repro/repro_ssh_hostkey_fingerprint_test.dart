// Repro：主机密钥指纹格式变更导致 SSH 连接失败的问题
//
// dartssh2 2.18.0 的 BREAKING 变更：传给 SSHHostkeyVerifyHandler 的
// fingerprint 从「MD5 原始字节」改为「OpenSSH 格式 `SHA256:<base64>` 字符串的
// UTF-8 字节」（见 dartssh2 CHANGELOG 2.18.0）。
//
// App 侧 _onVerifyHostKey（lib/services/ssh/ssh_client.dart）原按 MD5 原始字节做 hex 拼接，
// 导致在 dartssh2 2.22.5 下与旧格式保存值（MD5 hex）永远不一致，从而主机密钥校验失败、无法连接
// （用户反馈：SSH 突然连不上、认证不通过）。
//
// 修复方案（已经用户确认）：把旧格式保存值视为「曾成功连接过的服务器」放行，
// 且**仅在用户认证成功后**更新为标准的 SHA256 格式。
//
// 本测试连接真实 sshd 验证。`make test-live-sshd`（scripts/run-live-sshd-tests.sh）
// 会准备一次性 Docker sshd 和密钥并设置以下环境变量后执行；未设置时默认使用本机 sshd：
//   - REPRO_SSH_HOST / REPRO_SSH_PORT / REPRO_SSH_USER：连接目标（默认 127.0.0.1 / 22 / $USER）
//   - REPRO_SSH_HOST_KEY_PUB：sshd 的 ed25519 主机公钥（默认 /etc/ssh/ssh_host_ed25519_key.pub）
//   - REPRO_SSH_KEY：已加入 authorized_keys 的私钥（默认 /tmp/bugfix-repro-key）
//   - REPRO_SSH_WRONG_KEY：未注册的私钥（默认 /tmp/bugfix-repro-key-wrong）
@Tags(['repro', 'live-sshd'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_test/flutter_test.dart';

// // 从环境变量解析真实 sshd fixture 配置。
String _env(String name, String fallback) =>
    Platform.environment[name] ?? fallback;
final _host = _env('REPRO_SSH_HOST', '127.0.0.1');
final _port = int.parse(_env('REPRO_SSH_PORT', '22'));
final _user = _env('REPRO_SSH_USER', Platform.environment['USER'] ?? 'mox');
final _hostKeyPub = _env(
  'REPRO_SSH_HOST_KEY_PUB',
  '/etc/ssh/ssh_host_ed25519_key.pub',
);
final _key = _env('REPRO_SSH_KEY', '/tmp/bugfix-repro-key');
final _wrongKey = _env('REPRO_SSH_WRONG_KEY', '/tmp/bugfix-repro-key-wrong');
final _storageKey = 'hostkey_${_host}_${_port}_ssh-ed25519';

/// 使用指定私钥连接 sshd。
Future<void> _connect(SshClient client, String keyPath) => client.connect(
  host: _host,
  port: _port,
  username: _user,
  options: SshConnectOptions(privateKey: File(keyPath).readAsStringSync()),
  lightweight: true,
);

/// sshd 的 ed25519 主机公钥 blob（KEX 中传递的主机密钥本体）。
Uint8List _localHostKeyBlob() {
  final pubLine = File(_hostKeyPub).readAsLinesSync().first;
  return base64.decode(pubLine.split(' ')[1]);
}

/// 旧版 dartssh2（<= 2.17）传给 onVerifyHostKey 的 MD5 原始字节按 App hex 拼接格式转换后的值，
/// 即旧版本保存的指纹字符串。
String _legacyFingerprint() {
  return md5
      .convert(_localHostKeyBlob())
      .bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join(':');
}

/// sshd 的标准（SHA256）指纹。
String _sha256Fingerprint() {
  final digest = sha256.convert(_localHostKeyBlob()).bytes;
  final encoded = base64Encode(digest).replaceAll('=', '');
  return 'SHA256:$encoded';
}

void main() {
  setUp(() => SecureStorageService.setTestValues({}));
  tearDown(() => SecureStorageService.setTestValues(null));

  test('REPRO：对照实验——未保存指纹（全新）时可以正常连接', () async {
    final client = SshClient();
    await _connect(client, _key);
    expect(client.isConnected, isTrue);
    await client.disconnect();
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'REPRO：已保存旧格式（MD5 hex）时也能连接，并在认证成功后更新为 SHA256',
    () async {
      // // 模拟在旧版本已连接过的用户保存的指纹
      SecureStorageService.setTestValues({_storageKey: _legacyFingerprint()});

      final client = SshClient();
      await _connect(client, _key);
      // // 修复后：主机密钥校验通过并能连上
      expect(client.isConnected, isTrue);
      // // 认证成功后已更新为标准 SHA256 格式
      expect(
        await SecureStorageService().getHostKeyFingerprint(
          _host,
          _port,
          'ssh-ed25519',
        ),
        _sha256Fingerprint(),
      );
      await client.disconnect();
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('REPRO：已保存旧格式但认证失败时不更新为 SHA256', () async {
    SecureStorageService.setTestValues({_storageKey: _legacyFingerprint()});

    // // 用未加入 authorized_keys 的私钥使认证失败
    final client = SshClient();
    await expectLater(
      _connect(client, _wrongKey),
      throwsA(isA<SshAuthenticationError>()),
    );
    // // 认证失败时不更新已保存的指纹（保持旧格式）
    expect(
      await SecureStorageService().getHostKeyFingerprint(
        _host,
        _port,
        'ssh-ed25519',
      ),
      _legacyFingerprint(),
    );
  }, timeout: const Timeout(Duration(seconds: 60)));
}
