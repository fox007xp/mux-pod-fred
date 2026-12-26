// inventory: HERDR-CARET-MANAGER-TEST-000
/// herdr_caret_helper_manager.dart 的测试。
///
/// 用 FakeSshClient 记录 SSH 命令序列并返回 fixture 响应，验证 install（sha256sum
/// 跳过 / upload / chmod）、helper 执行（shellQuote 参数、64KB 截断、
/// JSON 校验）、失败分类与 install memo。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_installer.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manager.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_shell_args.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_ssh.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/sftp/sftp_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_sftp_client.dart';
import '../../../helpers/fake_ssh_client.dart';

/// 统计 openSftp 调用次数并可注入失败的 SshClient fake。
class _CountingSshClient extends FakeSshClient {
  int openSftpCalls = 0;
  bool failOpenSftp = false;

  @override
  Future<SftpClient> openSftp() async {
    openSftpCalls++;
    if (failOpenSftp) throw StateError('sftp unavailable');
    return sftpClient;
  }
}

/// 可替换特定路径 stat 大小的 SFTP fake。
///
/// 因为实现会通过 `sftp.stat(tempPath)` 校验上传后的临时文件，
/// 所以需要能返回与远端目标文件相同的 size。
class _StatAwareSftpClient extends FakeSftpClient {
  final Map<String, int> fileSizes = {};

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    final size = fileSizes[path];
    if (size != null) {
      return SftpFileAttrs(
        mode: SftpFileMode.value(0x81A4),
        size: size,
        modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
      );
    }
    return super.stat(path, followLink: followLink);
  }
}

class _StrictDirectorySftpClient extends _StatAwareSftpClient {
  final Set<String> directories = {'/'};

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    final fileSize = fileSizes[path];
    if (fileSize != null) {
      return SftpFileAttrs(mode: SftpFileMode.value(0x81A4), size: fileSize);
    }
    if (!directories.contains(path)) {
      throw SftpStatusError(SftpStatusCode.noSuchFile, 'No such file');
    }
    return SftpFileAttrs(mode: SftpFileMode.value(0x41ED));
  }

  @override
  Future<void> mkdir(String path, [SftpFileAttrs? attrs]) async {
    final parent = path.substring(0, path.lastIndexOf('/')).isEmpty
        ? '/'
        : path.substring(0, path.lastIndexOf('/'));
    if (!directories.contains(parent)) {
      throw SftpStatusError(SftpStatusCode.noSuchFile, 'Parent missing');
    }
    directories.add(path);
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

/// helper 返回的单行 JSON fixture。
String _helperJson({String paneId = 'w1:p1'}) =>
    '{"cursor":{"x":10,"y":4,"visible":true,"shape":0},'
    '"frameWidth":80,"frameHeight":24,"protocolVersion":17,'
    '"paneId":"$paneId"}';

class _Env {
  _Env({HerdrCaretBinaryLoader? loader}) {
    ssh = _CountingSshClient();
    sftp = _StatAwareSftpClient();
    ssh.sftpClient = sftp;
    manifest = _manifest();
    manager = HerdrCaretHelperManager(
      ssh: ssh,
      manifest: manifest,
      binaryLoader:
          loader ??
          (assetPath) async {
            loadedAssets.add(assetPath);
            return helperBytes;
          },
      sftpService: SftpService(),
    );
  }

  late final _CountingSshClient ssh;
  late final _StatAwareSftpClient sftp;
  late final HerdrCaretHelperManifest manifest;
  late final HerdrCaretHelperManager manager;
  final List<String> loadedAssets = [];
  final String cacheBase = '/cache';

  String get remoteDir => '$cacheBase/mux-pod/herdr-caret/$helperSha';
  String get remotePath => '$remoteDir/herdr-caret-helper';
  String get tempPath => '$remoteDir/.herdr-caret-helper.tmp';

  /// 标准 fixture：Linux x86_64、既有 helper 的 sha256 一致（跳过 upload）。
  void setUpLinux() {
    ssh.execOutputs['uname -s'] = 'Linux\n';
    ssh.execOutputs['uname -m'] = 'x86_64\n';
    ssh.execOutputs['XDG_CACHE_HOME'] = '$cacheBase\n';
    ssh.execOutputs['sha256sum'] = '$helperSha  $remotePath\n';
    ssh.execOutputs['--pane'] = _helperJson();
  }

  /// fixture: sha256sum 不一致（exit 1）→ upload → rename → chmod 経路。
  ///
  /// FakeSshClient 使用第一个匹配的 fixture，因此把临时文件的
  /// 校验命令插在目标 sha256sum 命令之前（优先匹配）。
  void setUpInstall() {
    ssh.execOutputs['uname -s'] = 'Linux\n';
    ssh.execOutputs['uname -m'] = 'x86_64\n';
    ssh.execOutputs['XDG_CACHE_HOME'] = '$cacheBase\n';
    ssh.execOutputs['.herdr-caret-helper.tmp'] = '$helperSha  $tempPath\n';
    ssh.execOutputs['sha256sum'] = '';
    ssh.execOutputs['--pane'] = _helperJson();
    ssh.execExitCodes['.herdr-caret-helper.tmp'] = 0;
    ssh.execExitCodes['sha256sum'] = 1;
    sftp.fileSizes[tempPath] = helperBytes.length;
  }

  HerdrStatus status({int protocol = 17, String? socket = '/tmp/herdr.sock'}) =>
      HerdrStatus(serverProtocol: protocol, socket: socket);

  Future<HerdrCaretHelperRunResult> run({
    String paneId = 'w1:p1',
    int cols = 80,
    int rows = 24,
    HerdrStatus? status,
  }) => manager.run(
    status: status ?? this.status(),
    paneId: paneId,
    cols: cols,
    rows: rows,
  );
}

/// 验证 [future] 以指定的失败分类失败。
Matcher _failsWith(HerdrCaretHelperFailure failure) => throwsA(
  isA<HerdrCaretHelperException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  setUpAll(() {
    helperBytes = _helperBytes();
    helperSha = hexSha256(helperBytes);
  });

  group('deriveClientSocket', () {
    test('从 herdr.sock 推导出 herdr-client.sock', () {
      expect(
        HerdrCaretShellArgs.deriveClientSocket('herdr.sock'),
        'herdr-client.sock',
      );
      expect(
        HerdrCaretShellArgs.deriveClientSocket('/tmp/x.sock'),
        '/tmp/x-client.sock',
      );
      expect(
        HerdrCaretShellArgs.deriveClientSocket('/run/user/1000/herdr.sock'),
        '/run/user/1000/herdr-client.sock',
      );
    });
  });

  group('isValidPaneId / shellQuote', () {
    test('isValidPaneId 仅允许 1..64 字符的可打印 ASCII', () {
      expect(HerdrCaretShellArgs.isValidPaneId('w1:p1'), isTrue);
      expect(HerdrCaretShellArgs.isValidPaneId(''), isFalse);
      expect(HerdrCaretShellArgs.isValidPaneId('a' * 65), isFalse);
      expect(HerdrCaretShellArgs.isValidPaneId('w1:p\x01'), isFalse);
    });

    test('shellQuote 按 POSIX 方式转义单引号', () {
      expect(HerdrCaretShellArgs.shellQuote('plain'), "'plain'");
      expect(HerdrCaretShellArgs.shellQuote(r"w1:p1'o'"), r"'w1:p1'\''o'\'''");
      expect(HerdrCaretShellArgs.shellQuote('a b'), "'a b'");
    });
  });

  group('run 成功（跳过 sha256sum 路径）', () {
    test('按 uname → cache base → sha256sum → 执行 helper 顺序执行', () async {
      final env = _Env()..setUpLinux();
      final result = await env.run();
      expect(result.remotePath, env.remotePath);
      expect(result.stdout, _helperJson());
      final cmds = env.ssh.execCommands;
      expect(cmds, contains('uname -s'));
      expect(cmds, contains('uname -m'));
      // m1 修复后的形式：格式串部分加了引号
      // （不加引号时 shell 去转义会在末尾多出 `n`，
      // 导致 cache base 变成 ~/.cachen 的回归验证）。
      expect(
        cmds,
        anyElement("printf '%s\\n' \"\${XDG_CACHE_HOME:-\$HOME/.cache}\""),
      );
      expect(cmds, anyElement(startsWith('sha256sum ')));
      expect(cmds, anyElement(contains('--pane ')));
      // 跳过路径不打开 SFTP，也不执行 chmod
      expect(env.ssh.openSftpCalls, 0);
      expect(cmds.any((c) => c.startsWith('chmod ')), isFalse);
    });

    test('将 XDG_CACHE_HOME 的值反映到部署路径中', () async {
      final env = _Env()..setUpLinux();
      final result = await env.run();
      expect(
        result.remotePath,
        '/cache/mux-pod/herdr-caret/$helperSha/herdr-caret-helper',
      );
    });

    test('helper 执行命令使用已 shellQuote 的参数拼接', () async {
      final env = _Env()..setUpLinux();
      await env.run(paneId: r"w1:p1'o'", cols: 100, rows: 30);
      final helperCmd = env.ssh.execCommands.firstWhere(
        (c) => c.contains('--pane '),
      );
      expect(helperCmd, contains("--socket '/tmp/herdr-client.sock'"));
      expect(
        helperCmd,
        contains('--pane ${HerdrCaretShellArgs.shellQuote(r"w1:p1'o'")}'),
      );
      expect(helperCmd, contains('--protocol 17'));
      expect(helperCmd, contains('--cols 100'));
      expect(helperCmd, contains('--rows 30'));
      expect(helperCmd, contains('--timeout-ms 1000'));
      // hyperlinks/scrollback-links 会传 --api-socket，
      // 而 caret 不传（保持原行为）。
      expect(helperCmd, isNot(contains('--api-socket')));
    });

    test('protocol 22 属于支持范围，使用 '
        '--protocol 22 调用 helper', () async {
      final env = _Env()..setUpLinux();
      await env.run(status: env.status(protocol: 22));
      final helperCmd = env.ssh.execCommands.firstWhere(
        (c) => c.contains('--pane '),
      );
      expect(helperCmd, contains('--protocol 22'));
    });

    test('install memo：同一 SshClient 第 2 次 run 不再执行 uname', () async {
      final env = _Env()..setUpLinux();
      await env.run(paneId: 'w1:p1');
      await env.run(paneId: 'w1:p2');
      expect(env.ssh.execCommands.where((c) => c == 'uname -s'), hasLength(1));
      expect(env.ssh.execCommands.where((c) => c == 'uname -m'), hasLength(1));
      expect(
        env.ssh.execCommands.where((c) => c.contains('--pane ')),
        hasLength(2),
      );
      expect(env.ssh.openSftpCalls, 0);
      // helper 执行不做 memo，每次都会运行（执行频率由 reader 侧契约控制）
      expect(env.loadedAssets, hasLength(1));
    });
  });

  group('install（upload 路径）', () {
    test('首次部署即使 cache base 目录不存在也会从父目录逐级创建', () async {
      final env = _Env()..setUpInstall();
      final strict = _StrictDirectorySftpClient();
      env.ssh.sftpClient = strict;
      env.ssh.execOutputs['.herdr-caret-helper.tmp'] =
          '$helperSha  ${env.tempPath}\n';
      strict.fileSizes[env.tempPath] = helperBytes.length;
      await env.run();
      expect(strict.directories, contains('/cache/mux-pod/herdr-caret'));
      expect(strict.directories, contains(env.remoteDir));
    });

    test('sha256sum 不一致时执行 upload → 校验 → rename → chmod 0700', () async {
      final env = _Env()..setUpInstall();
      final result = await env.run();
      expect(result.remotePath, env.remotePath);
      expect(env.ssh.openSftpCalls, 1);
      // 上传的字节流与 bundle fixture 一致
      expect(env.sftp.openedFiles, hasLength(1));
      expect(env.sftp.openedFiles.single.content.length, helperBytes.length);
      // 上传后针对临时文件再次执行 sha256 校验
      expect(env.ssh.execCommands, contains("sha256sum '${env.tempPath}'"));
      // 校验成功后 rename，随后 chmod 0700
      expect(env.sftp.renameCalls, [(env.tempPath, env.remotePath)]);
      final chmod = env.ssh.execCommands.firstWhere(
        (c) => c.startsWith('chmod '),
      );
      expect(chmod, "chmod 0700 '${env.remotePath}'");
    });

    test('install memo：第 2 次 run 不再重复 upload', () async {
      final env = _Env()..setUpInstall();
      await env.run();
      await env.run();
      expect(env.ssh.execCommands.where((c) => c == 'uname -s'), hasLength(1));
      expect(env.ssh.openSftpCalls, 1);
      expect(
        env.ssh.execCommands.where((c) => c.contains('--pane ')),
        hasLength(2),
      );
    });

    test('chmod 非零退出则报 execFailed', () async {
      final env = _Env()..setUpInstall();
      env.ssh.execExitCodes['chmod'] = 1;
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.execFailed),
      );
    });
  });

  group('helper 输出校验', () {
    test('非 JSON 输出以 invalidOutput 拒绝', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execOutputs['--pane'] = 'hello world';
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });

    test('输出超过 64KB 时截断后返回', () async {
      final env = _Env()..setUpLinux();
      final head =
          '{"cursor":null,"frameWidth":80,"frameHeight":24,'
          '"protocolVersion":17,"paneId":"w1:p1"}';
      // 填充内容使前 64KB 末尾恰好为 '}'，同时总长度超过 64KB
      final n = HerdrCaretHelperManager.maxStdoutBytes - 1 - head.length;
      final long = '$head${'A' * n}}B';
      expect(long.length, greaterThan(HerdrCaretHelperManager.maxStdoutBytes));
      env.ssh.execOutputs['--pane'] = long;
      final result = await env.run();
      expect(result.stdout.length, HerdrCaretHelperManager.maxStdoutBytes);
      expect(result.stdout.endsWith('}'), isTrue);
    });

    test('helper 输出为空（exit 0）时以 invalidOutput 拒绝', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execOutputs['--pane'] = '';
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
    });
  });

  group('失败分类', () {
    test('unsupportedProtocol：protocol 18 在执行前失败', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(protocol: 18)),
        _failsWith(HerdrCaretHelperFailure.unsupportedProtocol),
      );
      expect(env.ssh.execCommands, isEmpty);
    });

    test('unsupported：无 API socket 时失败', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(status: env.status(socket: null)),
        _failsWith(HerdrCaretHelperFailure.unsupported),
      );
      expect(env.ssh.execCommands, isEmpty);
    });

    test('unsupported：Darwin（非 Linux）失败', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execOutputs['uname -s'] = 'Darwin\n';
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.unsupported),
      );
    });

    test('unsupported：未知架构失败', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execOutputs['uname -m'] = 'mips64\n';
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.unsupported),
      );
    });

    test('invalidOutput：pane ID 格式非法时在执行前失败', () async {
      final env = _Env()..setUpLinux();
      await expectLater(
        env.run(paneId: ''),
        _failsWith(HerdrCaretHelperFailure.invalidOutput),
      );
      expect(env.ssh.execCommands, isEmpty);
    });

    test('connectFailed：uname -s 非零退出', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execExitCodes['uname -s'] = 1;
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.connectFailed),
      );
    });

    test('connectFailed：uname -m 输出为空', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execOutputs['uname -m'] = '';
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.connectFailed),
      );
    });

    test('hashMismatch：bundle 字节流与 manifest 不一致', () async {
      final env = _Env(loader: (_) async => Uint8List.fromList([9, 9, 9, 9]))
        ..setUpLinux();
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.hashMismatch),
      );
    });

    test('uploadFailed：无法打开 SFTP 会话', () async {
      final env = _Env()..setUpInstall();
      env.ssh.failOpenSftp = true;
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.uploadFailed),
      );
    });

    test('hashMismatch：upload 后 sha256/size 复核不一致', () async {
      final env = _Env()..setUpInstall();
      env.ssh.execOutputs['.herdr-caret-helper.tmp'] = '0' * 64;
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.hashMismatch),
      );
      // 不一致时删除临时文件
      expect(env.sftp.removeCalls, [env.tempPath]);
    });

    test('execFailed：helper 非零退出', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execExitCodes['--pane'] = 1;
      await expectLater(
        env.run(),
        _failsWith(HerdrCaretHelperFailure.execFailed),
      );
    });

    test('timeout：helper 执行超时', () async {
      final env = _Env()..setUpLinux();
      env.ssh.execExceptions['--pane'] = TimeoutException('timed out');
      await expectLater(env.run(), _failsWith(HerdrCaretHelperFailure.timeout));
    });
  });

  group('installer 共享', () {
    test('未注入 installer 时 getter 返回内部创建的 installer', () {
      final env = _Env()..setUpLinux();
      expect(env.manager.installer, isA<HerdrCaretInstaller>());
    });

    test('注入 installer 后 getter 返回同一实例', () {
      final env = _Env()..setUpLinux();
      final sharedInstaller = HerdrCaretInstaller(
        ssh: env.ssh,
        manifest: env.manifest,
        sshRunner: HerdrCaretSshRunner(env.ssh),
      );
      final manager = HerdrCaretHelperManager(
        ssh: env.ssh,
        manifest: env.manifest,
        installer: sharedInstaller,
      );
      expect(manager.installer, same(sharedInstaller));
    });

    test('注入已部署完成的 installer 后，该 manager 的 run() 不会 '
        '重复执行 install（uname、sha256sum、upload）', () async {
      final env = _Env()..setUpLinux();
      final sharedInstaller = HerdrCaretInstaller(
        ssh: env.ssh,
        manifest: env.manifest,
        sshRunner: HerdrCaretSshRunner(env.ssh),
        binaryLoader: (assetPath) async => helperBytes,
        sftpService: SftpService(),
      );
      // 模拟 caret 的 manager 先调用并已完成部署的状态。
      await sharedInstaller.ensureInstalled(
        HerdrCaretHelperManager.defaultRunTimeout,
      );
      env.ssh.execCommands.clear();

      final hyperlinkManager = HerdrCaretHelperManager(
        ssh: env.ssh,
        manifest: env.manifest,
        installer: sharedInstaller,
      );
      final result = await hyperlinkManager.run(
        status: env.status(),
        paneId: 'w1:p2',
        cols: 80,
        rows: 24,
      );
      expect(result.remotePath, env.remotePath);
      // 因为共享了已完成部署的 installer，uname 等不会重复执行。
      expect(env.ssh.execCommands.where((c) => c == 'uname -s'), isEmpty);
      expect(env.ssh.openSftpCalls, 0);
      // helper 本身每次都会执行（不做 single-flight 的契约不变）。
      expect(
        env.ssh.execCommands.where((c) => c.contains('--pane ')),
        hasLength(1),
      );
    });

    test('未指定 installer 时与既有行为一致，由 binaryLoader/sftpService 内部创建', () async {
      // 既有「未指定时内部生成」路径的测试（run 成功组）已在其它组验证
      // 原样通过。这里仅再次确认 getter 不为 null（回归固定点）。
      final env = _Env()..setUpLinux();
      final result = await env.run();
      expect(result.remotePath, env.remotePath);
      expect(env.manager.installer, isNotNull);
    });
  });
}
