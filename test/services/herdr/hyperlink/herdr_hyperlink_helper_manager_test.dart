/// herdr_hyperlink_helper_manager.dart 的测试。
///
/// 用 FakeSshClient 记录 SSH 命令序列并返回 fixture 响应，验证 `hyperlinks`
/// 子命令的执行（参数、64KB 截断、JSON 校验）与失败分类。
/// install 路径本身（sha256sum skip / upload / chmod）已在 caret 的
/// `herdr_caret_helper_manager_test.dart` 中验证过，这里
/// 只用 skip 路径（既有哈希一致），聚焦 manager 特有的差异。
///
/// protocol 的值引用生成物的常量（[kHerdrHyperlinkSupportedProtocols]），
/// （这样 allow-list 内容变化时也不必
/// 修改测试）。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_version.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_helper_manager.dart';
import 'package:flutter_muxpod/services/sftp/sftp_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_sftp_client.dart';
import '../../../helpers/fake_ssh_client.dart';

/// 统计 openSftp 调用的 SshClient fake（skip 路径下应为 0 次）。
class _CountingSshClient extends FakeSshClient {
  int openSftpCalls = 0;

  @override
  Future<SftpClient> openSftp() async {
    openSftpCalls++;
    return sftpClient;
  }
}

Uint8List _helperBytes() =>
    Uint8List.fromList(List.generate(256, (i) => i & 0xFF));

late final Uint8List helperBytes;
late final String helperSha;

HerdrCaretHelperManifest _manifest() => HerdrCaretHelperManifest.fromJson(
  jsonEncode({
    'version': 1,
    'helperName': 'herdr-caret-helper',
    'platforms': [
      {
        'id': 'linux-x86_64',
        'os': 'linux',
        'arch': 'x86_64',
        'asset': 'assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper',
        'size': helperBytes.length,
        'sha256': helperSha,
      },
    ],
  }),
);

/// 支持的 protocol 之一（用首个，避免依赖 allow-list 的具体内容）。
int get _supportedProtocol => kHerdrHyperlinkSupportedProtocols.first;

/// 与 `hyperlinks` 输出格式一致的 fixture。
String _hyperlinkJson({
  String paneId = 'w1:p2',
  int? protocolVersion,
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
    [3, '9f1c000000000000'],
  ],
}) => jsonEncode({
  'paneId': paneId,
  'protocolVersion': protocolVersion ?? _supportedProtocol,
  'frameWidth': frameWidth,
  'frameHeight': frameHeight,
  'truncated': truncated,
  'links': links,
  'rowHashes': rowHashes,
});

class _Env {
  _Env() {
    ssh = _CountingSshClient();
    sftp = FakeSftpClient();
    ssh.sftpClient = sftp;
    manifest = _manifest();
    manager = HerdrHyperlinkHelperManager(
      ssh: ssh,
      manifest: manifest,
      binaryLoader: (assetPath) async => helperBytes,
      sftpService: SftpService(),
    );
  }

  late final _CountingSshClient ssh;
  late final FakeSftpClient sftp;
  late final HerdrCaretHelperManifest manifest;
  late final HerdrHyperlinkHelperManager manager;
  final String cacheBase = '/cache';

  String get remoteDir => '$cacheBase/mux-pod/herdr-caret/$helperSha';
  String get remotePath => '$remoteDir/herdr-caret-helper';

  /// 把 install 固定为 skip 路径（既有哈希一致），
  /// 并注入 `hyperlinks` 响应。
  void setUpLinux({String? hyperlinkOutput, int? hyperlinkExitCode}) {
    ssh.execOutputs['uname -s'] = 'Linux\n';
    ssh.execOutputs['uname -m'] = 'x86_64\n';
    ssh.execOutputs['XDG_CACHE_HOME'] = '$cacheBase\n';
    ssh.execOutputs['sha256sum'] = '$helperSha  $remotePath\n';
    ssh.execOutputs['hyperlinks'] = hyperlinkOutput ?? _hyperlinkJson();
    if (hyperlinkExitCode != null) {
      ssh.execExitCodes['hyperlinks'] = hyperlinkExitCode;
    }
  }

  HerdrStatus status({int? protocol, String? socket = '/tmp/herdr.sock'}) =>
      HerdrStatus(
        serverProtocol: protocol ?? _supportedProtocol,
        socket: socket,
      );

  Future<PaneHyperlinks> run({
    String paneId = 'w1:p2',
    int cols = 120,
    int rows = 40,
    HerdrStatus? status,
  }) => manager.run(
    status: status ?? this.status(),
    paneId: paneId,
    cols: cols,
    rows: rows,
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
    test('把正常 JSON 转换为 PaneHyperlinks（unmodifiable collections）', () async {
      final env = _Env()..setUpLinux();
      final result = await env.run();

      expect(result.frameWidth, 120);
      expect(result.frameHeight, 40);
      expect(result.truncated, isFalse);
      expect(result.links, hasLength(1));
      expect(result.links.single.url, 'https://example.com/');
      expect(result.links.single.ranges.single.row, 3);
      expect(result.links.single.ranges.single.startCol, 10);
      expect(result.links.single.ranges.single.endCol, 24);
      expect(result.rowFingerprints, {3: '9f1c000000000000'});

      expect(
        () => result.links.add(result.links.first),
        throwsUnsupportedError,
        reason: 'links 应为 unmodifiable',
      );
      expect(
        () => result.links.single.ranges.add(result.links.single.ranges.first),
        throwsUnsupportedError,
        reason: 'ranges 应为 unmodifiable',
      );
      expect(
        () => result.rowFingerprints[99] = 'x',
        throwsUnsupportedError,
        reason: 'rowFingerprints 应为 unmodifiable',
      );

      // skip 路径（既有哈希一致）下不打开 SFTP。
      expect(env.ssh.openSftpCalls, 0);
      expect(env.ssh.execCommands, anyElement(contains('hyperlinks')));
      expect(
        env.ssh.execCommands,
        anyElement(contains('--max-output-bytes \'60000\'')),
      );
    });

    test('hyperlinks 的执行命令带 --api-socket（helper 能读到真实 pty '
        '尺寸就用它，读不到则回退到 --cols/--rows）', () async {
      final env = _Env()..setUpLinux();
      await env.run();

      expect(
        env.ssh.execCommands,
        anyElement(contains("--api-socket '/tmp/herdr.sock'")),
      );
    });

    test('没有链接的 pane 返回空列表', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: jsonEncode({
            'paneId': 'w1:p2',
            'protocolVersion': _supportedProtocol,
            'frameWidth': 80,
            'frameHeight': 24,
            'truncated': false,
            'links': [],
            'rowHashes': [],
          }),
        );
      final result = await env.run(cols: 80, rows: 24);
      expect(result.links, isEmpty);
      expect(result.rowFingerprints, isEmpty);
    });
  });

  group('run 失败（前提条件）', () {
    test('allow-list 之外的 protocol 为 unsupportedProtocol', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(protocol: 999)),
        _failsWith(HerdrCaretHelperFailure.unsupportedProtocol),
      );
    });

    test('没有 API socket 时为 unsupported', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(socket: null)),
        _failsWith(HerdrCaretHelperFailure.unsupported),
      );
    });

    test('非法的 paneId 为 invalidOutput', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(paneId: 'w1:p\x01'),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('超出范围的 cols/rows 为 invalidOutput', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(cols: -1),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });
  });

  group('run 失败（helper 执行）', () {
    test('helper 非 0 退出为 execFailed', () async {
      final env = _Env()..setUpLinux(hyperlinkExitCode: 1);
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.execFailed),
      );
    });
  });

  group('run 失败（JSON 校验: 类型、尺寸、范围边界）', () {
    test('非 JSON 输出为 invalidOutput', () async {
      final env = _Env()..setUpLinux(hyperlinkOutput: 'not json');
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('paneId 不一致为 invalidOutput（检测错误响应与 stale）', () async {
      final env = _Env()
        ..setUpLinux(hyperlinkOutput: _hyperlinkJson(paneId: 'w2:p9'));
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('protocolVersion 与请求的 status.serverProtocol 不一致时'
        ' 为 invalidOutput（allow-list 内不一致也拒绝）', () async {
      final mismatched = _supportedProtocol == 999 ? 998 : 999;
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(protocolVersion: mismatched),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('range 的 row 不小于 frameHeight 时为 invalidOutput（边界检查）', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            frameHeight: 40,
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [40, 0, 5],
                ],
              },
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('range 的 endCol 不小于 frameWidth 时为 invalidOutput（边界检查）', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            frameWidth: 120,
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [3, 0, 120],
                ],
              },
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('rowHashes 的 row 不小于 frameHeight 时为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            frameHeight: 40,
            rowHashes: const [
              [40, '9f1c000000000000'],
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('rowHashes 的 hex 不是 16 位小写 hex 格式时为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            rowHashes: const [
              [3, 'ABCD'],
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('links[].url 为空字符串时为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            links: const [
              {
                'url': '',
                'ranges': [
                  [3, 0, 5],
                ],
              },
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('rowHashes 的 row 重复时为 invalidOutput（'
        '防止转 Map 时被静默覆盖）', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            rowHashes: const [
              [3, '9f1c000000000000'],
              [3, '03ab000000000000'],
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('range 的 startCol > endCol 为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [3, 24, 10],
                ],
              },
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('links[].ranges 为空数组时为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            links: const [
              {'url': 'https://example.com/', 'ranges': <Object?>[]},
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('links[].url 含控制字符（C0/DEL）时为 invalidOutput（'
        '不做 scheme 许可判定）', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            links: const [
              {
                'url': 'https://example.com/\x07evil',
                'ranges': [
                  [3, 10, 24],
                ],
              },
            ],
          ),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('校验失败的异常消息不含 stdout 正文、URL、socket path', () async {
      const secretUrl = 'https://secret.example.com/token=abc123';
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: _hyperlinkJson(
            links: const [
              {
                'url': '$secretUrl\x07',
                'ranges': [
                  [3, 10, 24],
                ],
              },
            ],
          ),
        );
      try {
        await env.run();
        fail('本应为 invalidOutput 却成功了');
      } on HerdrCaretHelperException catch (e) {
        expect(e.message, isNot(contains(secretUrl)));
        expect(e.message, isNot(contains('/tmp/herdr.sock')));
      }
    });

    test('truncated 不是 bool 时为 invalidOutput', () async {
      final env = _Env()
        ..setUpLinux(
          hyperlinkOutput: jsonEncode({
            'paneId': 'w1:p2',
            'protocolVersion': _supportedProtocol,
            'frameWidth': 120,
            'frameHeight': 40,
            'truncated': 'yes',
            'links': [],
            'rowHashes': [],
          }),
        );
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });
  });
}
