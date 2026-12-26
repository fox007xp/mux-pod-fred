/// herdr_scrollback_link_helper_manager.dart 的测试。
///
/// install 路径本身已由 caret 的 `herdr_caret_helper_manager_test.dart`
/// 前置校验已由前置测试覆盖，这里只走哈希一致的 skip 路径
/// 聚焦于 manager 自身差异（参数构造、JSON 校验）。protocol 值由生成物提供
/// 常量（[kHerdrScrollbackLinkSupportedProtocols]）。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_version.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import 'package:flutter_muxpod/services/sftp/sftp_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_sftp_client.dart';
import '../../../helpers/fake_ssh_client.dart';

class _CountingSshClient extends FakeSshClient {
  int openSftpCalls = 0;

  /// 非 0 退出码时返回的 stderr（默认空字符串，仅 busy 识别测试替换）。
  String stderrOverride = '';

  @override
  Future<SftpClient> openSftp() async {
    openSftpCalls++;
    return sftpClient;
  }

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    final base = await super.execWithExitCode(command, timeout: timeout);
    if (stderrOverride.isEmpty) return base;
    return (
      stdout: base.stdout,
      stderr: stderrOverride,
      exitCode: base.exitCode,
    );
  }
}

Uint8List _helperBytes([int seed = 0]) =>
    Uint8List.fromList(List.generate(256, (i) => (i + seed) & 0xFF));

late final Uint8List helperBytes;
late final String helperSha;

HerdrCaretHelperManifest _manifest([Uint8List? bytes, String? sha]) =>
    HerdrCaretHelperManifest.fromJson(
      jsonEncode({
        'version': 1,
        'helperName': 'herdr-caret-helper',
        'platforms': [
          {
            'id': 'linux-x86_64',
            'os': 'linux',
            'arch': 'x86_64',
            'asset':
                'assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper',
            'size': (bytes ?? helperBytes).length,
            'sha256': sha ?? helperSha,
          },
        ],
      }),
    );

/// 受支持的某个 protocol 版本（取列表第一个，避免依赖白名单具体顺序内容）。
int get _supportedProtocol => kHerdrScrollbackLinkSupportedProtocols.first;

Map<String, Object?> _window({
  int requestedOffset = 120,
  int actualOffset = 120,
  int frameWidth = 120,
  int frameHeight = 40,
  bool truncated = false,
  List<Map<String, Object?>> links = const [
    {
      'url': 'https://example.com/',
      'ranges': [
        [3, 10, 24],
      ],
    },
  ],
  List<List<Object?>> rowHashes = const [
    [0, '9f1c000000000000'],
  ],
}) => {
  'requestedOffset': requestedOffset,
  'actualOffset': actualOffset,
  'frameWidth': frameWidth,
  'frameHeight': frameHeight,
  'truncated': truncated,
  'links': links,
  'rowHashes': rowHashes,
};

/// 符合 `scrollback-links` 输出格式的 fixture。
String _scrollbackLinksJson({
  String paneId = 'w1:p2',
  int? protocolVersion,
  String restore = 'exact',
  List<Map<String, Object?>>? windows,
}) => jsonEncode({
  'paneId': paneId,
  'protocolVersion': protocolVersion ?? _supportedProtocol,
  'restore': restore,
  'windows': windows ?? [_window()],
});

class _Env {
  _Env({Uint8List? helperBytesOverride, String? helperShaOverride})
    : _bytes = helperBytesOverride ?? helperBytes,
      sha = helperShaOverride ?? helperSha {
    ssh = _CountingSshClient();
    sftp = FakeSftpClient();
    ssh.sftpClient = sftp;
    manifest = _manifest(_bytes, sha);
    manager = HerdrScrollbackLinkHelperManager(
      ssh: ssh,
      manifest: manifest,
      binaryLoader: (assetPath) async => _bytes,
      sftpService: SftpService(),
    );
  }

  final Uint8List _bytes;

  /// 此环境变量使用的 helper 的 sha256（默认取全局 [helperSha]。
  /// 不同版本 lock-dir 的测试会传其它值）。
  final String sha;

  late final _CountingSshClient ssh;
  late final FakeSftpClient sftp;
  late final HerdrCaretHelperManifest manifest;
  late final HerdrScrollbackLinkHelperManager manager;
  final String cacheBase = '/cache';

  String get remoteDir => '$cacheBase/mux-pod/herdr-caret/$sha';
  String get remotePath => '$remoteDir/herdr-caret-helper';

  void setUpLinux({String? output, int? exitCode}) {
    ssh.execOutputs['uname -s'] = 'Linux\n';
    ssh.execOutputs['uname -m'] = 'x86_64\n';
    ssh.execOutputs['XDG_CACHE_HOME'] = '$cacheBase\n';
    ssh.execOutputs['sha256sum'] = '$sha  $remotePath\n';
    ssh.execOutputs['scrollback-links'] = output ?? _scrollbackLinksJson();
    if (exitCode != null) {
      ssh.execExitCodes['scrollback-links'] = exitCode;
    }
  }

  HerdrStatus status({int? protocol, String? socket = '/tmp/herdr.sock'}) =>
      HerdrStatus(
        serverProtocol: protocol ?? _supportedProtocol,
        socket: socket,
      );

  Future<ScrollbackLinksResult> run({
    String paneId = 'w1:p2',
    int cols = 120,
    List<int> offsetsFromBottom = const [120],
    HerdrStatus? status,
  }) => manager.run(
    status: status ?? this.status(),
    paneId: paneId,
    cols: cols,
    offsetsFromBottom: offsetsFromBottom,
  );
}

Matcher _failsWith(HerdrCaretHelperFailure failure) => throwsA(
  isA<HerdrCaretHelperException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  setUpAll(() {
    helperBytes = _helperBytes();
    helperSha = hexSha256(helperBytes);
  });

  group('run 成功', () {
    test('将正常 JSON 转换为 ScrollbackLinksResult', () async {
      final env = _Env()..setUpLinux();
      final result = await env.run();

      expect(result.restore, ScrollbackLinkRestore.exact);
      expect(result.windows, hasLength(1));
      final window = result.windows.single;
      expect(window.requestedOffset, 120);
      expect(window.actualOffset, 120);
      expect(window.hyperlinks.frameWidth, 120);
      expect(window.hyperlinks.frameHeight, 40);
      expect(window.hyperlinks.links.single.url, 'https://example.com/');
      expect(window.hyperlinks.rowFingerprints, {0: '9f1c000000000000'});

      expect(
        () => result.windows.add(result.windows.first),
        throwsUnsupportedError,
      );

      // 跳过路径（已有哈希一致）不打开 SFTP。
      expect(env.ssh.openSftpCalls, 0);
      final cmd = env.ssh.execCommands.firstWhere(
        (c) => c.contains('scrollback-links'),
      );
      expect(cmd, contains('--api-socket'));
      expect(cmd, contains("--window '120'"));
      expect(cmd, contains("--restore-budget-ms '700'"));
      expect(cmd, contains("--max-output-bytes '60000'"));
      // lock-dir 是 sha256 目录的父目录。
      expect(
        cmd,
        contains("--lock-dir '${env.cacheBase}/mux-pod/herdr-caret/locks'"),
      );
      expect(cmd, isNot(contains('--rows')));
    });

    test('不同的 sha256（remotePath）也传入相同的 --lock-dir'
        '（不同版本客户端之间也能对同一 pane 生效互斥）', () async {
      final envA = _Env()..setUpLinux();
      final envB = _Env(
        helperBytesOverride: _helperBytes(1),
        helperShaOverride: hexSha256(_helperBytes(1)),
      )..setUpLinux();

      await envA.run();
      await envB.run();

      String lockDirArgOf(_Env env) {
        final cmd = env.ssh.execCommands.firstWhere(
          (c) => c.contains('scrollback-links'),
        );
        final match = RegExp(r"--lock-dir '([^']*)'").firstMatch(cmd);
        expect(match, isNotNull, reason: '找不到 --lock-dir: $cmd');
        return match!.group(1)!;
      }

      expect(envA.remotePath, isNot(envB.remotePath));
      expect(lockDirArgOf(envA), lockDirArgOf(envB));
      expect(lockDirArgOf(envA), '${envA.cacheBase}/mux-pod/herdr-caret/locks');
    });

    test('多个窗口（--window 最多 3 个）按请求顺序对应', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(
            windows: [
              _window(requestedOffset: 0, actualOffset: 0),
              _window(requestedOffset: 60, actualOffset: 60),
              _window(requestedOffset: 120, actualOffset: 118),
            ],
          ),
        );
      final result = await env.run(offsetsFromBottom: const [0, 60, 120]);
      expect(result.windows, hasLength(3));
      expect(result.windows.map((w) => w.requestedOffset), [0, 60, 120]);

      final cmd = env.ssh.execCommands.firstWhere(
        (c) => c.contains('scrollback-links'),
      );
      expect(cmd, contains("--window '0' --window '60' --window '120'"));
    });
  });

  group('run 失敗（前提条件）', () {
    test('不在 allow-list 内的 protocol 返回 unsupportedProtocol', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(protocol: 999)),
        _failsWith(HerdrCaretHelperFailure.unsupportedProtocol),
      );
    });

    test('无 API socket 时返回 unsupported', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(socket: null)),
        _failsWith(HerdrCaretHelperFailure.unsupported),
      );
    });

    test('offsetsFromBottom 为空时返回 invalidOutput', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(offsetsFromBottom: const []),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('offsetsFromBottom 有 4 个及以上时返回 invalidOutput', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(offsetsFromBottom: const [0, 1, 2, 3]),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });
  });

  group('run 失败（helper 执行）', () {
    test('helper 非 0 退出返回 execFailed', () async {
      final env = _Env()..setUpLinux(exitCode: 1);
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.execFailed),
      );
    });

    test('stderr 为 {"error":"busy"} 时 helperErrorKind 为 busy'
        '（executor 自身的 busy 提取见 herdr_caret_helper_executor_test.dart'
        ' 中已验证，这里确认 manager 也能透传）', () async {
      final env = _Env()
        ..setUpLinux(exitCode: 1)
        ..ssh.stderrOverride = '{"error":"busy"}';
      try {
        await env.run();
        fail('本应以非 0 退出却成功了');
      } on HerdrCaretHelperException catch (e) {
        expect(e.failure, HerdrCaretHelperFailure.execFailed);
        expect(e.helperErrorKind, HerdrHelperErrorKind.busy);
      }
    });
  });

  group('run 失败（JSON 验证）', () {
    test('paneId 不匹配返回 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(output: _scrollbackLinksJson(paneId: 'w2:p9'));
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('protocolVersion 不匹配返回 invalidOutput', () async {
      final mismatched = _supportedProtocol == 999 ? 998 : 999;
      final env = _Env()
        ..setUpLinux(output: _scrollbackLinksJson(protocolVersion: mismatched));
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('restore 不是 4 个值时返回 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(output: _scrollbackLinksJson(restore: 'weird'));
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('windows 数量与请求数量不一致时返回 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(
            windows: [
              _window(requestedOffset: 120),
              _window(requestedOffset: 60),
            ],
          ),
        );
      await expectLater(
        env.run(offsetsFromBottom: const [120]),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('requestedOffset 与请求顺序、数值不一致时返回 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(windows: [_window(requestedOffset: 60)]),
        );
      await expectLater(
        env.run(offsetsFromBottom: const [120]),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('actualOffset 为负数时返回 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(windows: [_window(actualOffset: -1)]),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('窗口内 rowHashes 重复返回 invalidOutput（与 hyperlinks 相同校验）', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(
            windows: [
              _window(
                rowHashes: const [
                  [0, '9f1c000000000000'],
                  [0, '03ab000000000000'],
                ],
              ),
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('窗口内 links[].url 含控制字符返回 invalidOutput（与 hyperlinks 相同校验）', () async {
      final env = _Env()
        ..setUpLinux(
          output: _scrollbackLinksJson(
            windows: [
              _window(
                links: const [
                  {
                    'url': 'https://example.com/\x07evil',
                    'ranges': [
                      [3, 10, 24],
                    ],
                  },
                ],
              ),
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });
  });
}
