/// herdr_caret_helper_executor.dart 的测试（子命令支持、
/// SSH 执行超时与 helper `--timeout-ms` 分离、子命令
/// allow-list、附加参数由 executor 自行 quote）。
///
/// 让 FakeSshClient 记录命令字符串，直接验证 caret（既有兼容）、hyperlinks、
/// scrollback-links 三种命令的拼接结果。
library;

import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_executor.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_shell_args.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_ssh.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_ssh_client.dart';

const _manifest = HerdrCaretHelperManifest(
  version: 1,
  helperName: 'herdr-caret-helper',
  platforms: [],
);

const _installation = HerdrCaretInstallation(
  remotePath: '/cache/mux-pod/herdr-caret/abc/herdr-caret-helper',
  sha256: 'abc',
);

class _Env {
  _Env() {
    ssh = FakeSshClient();
    // 以所有调用共有的 `--pane` 作为 fixture 键（caret /
    // hyperlinks / scrollback-links 命令中都包含它）。
    ssh.execOutputs['--pane'] = '{"ok":true}';
  }

  late final FakeSshClient ssh;

  HerdrCaretHelperExecutor get executor => HerdrCaretHelperExecutor(
    sshRunner: HerdrCaretSshRunner(ssh),
    manifest: _manifest,
  );

  String get lastCommand => ssh.execCommands.last;
}

void main() {
  group('caret 兼容（省略 subcommand）', () {
    test('拼接出与既有版本完全相同的命令字符串', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p1',
        cols: 80,
        rows: 24,
        protocol: 17,
        timeout: const Duration(milliseconds: 1000),
      );
      expect(
        env.lastCommand,
        "${HerdrCaretShellArgs.shellQuote(_installation.remotePath)}"
        " --socket '/tmp/herdr-client.sock'"
        " --pane 'w1:p1'"
        ' --protocol 17'
        ' --cols 80'
        ' --rows 24'
        ' --timeout-ms 1000',
      );
    });
  });

  group('hyperlinks（指定 subcommand、rows、postTimeoutArgs）', () {
    test('拼接子命令、--rows 以及 --timeout-ms 之后的附加标志', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        subcommand: HerdrCaretHelperSubcommand.hyperlinks,
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p2',
        cols: 120,
        rows: 40,
        protocol: 22,
        timeout: const Duration(milliseconds: 1000),
        helperTimeout: const Duration(milliseconds: 1000),
        postTimeoutArgs: const [('--max-output-bytes', '60000')],
      );
      expect(
        env.lastCommand,
        "${HerdrCaretShellArgs.shellQuote(_installation.remotePath)}"
        ' hyperlinks'
        " --socket '/tmp/herdr-client.sock'"
        " --pane 'w1:p2'"
        ' --protocol 22'
        ' --cols 120'
        ' --rows 40'
        ' --timeout-ms 1000'
        " --max-output-bytes '60000'",
      );
    });
  });

  group(
    'scrollback-links（apiSocket、省略 rows、preTimeoutArgs、postTimeoutArgs）',
    () {
      test('--api-socket 出现在 --socket 之前，且不出现 --rows', () async {
        final env = _Env();
        await env.executor.runHelper(
          _installation,
          subcommand: HerdrCaretHelperSubcommand.scrollbackLinks,
          apiSocket: '/tmp/herdr.sock',
          clientSocket: '/tmp/herdr-client.sock',
          paneId: 'w1:p2',
          cols: 120,
          preTimeoutArgs: const [('--window', '120')],
          protocol: 22,
          timeout: const Duration(milliseconds: 3200),
          helperTimeout: const Duration(milliseconds: 1500),
          postTimeoutArgs: const [
            ('--restore-budget-ms', '700'),
            ('--max-output-bytes', '60000'),
          ],
        );
        expect(
          env.lastCommand,
          "${HerdrCaretShellArgs.shellQuote(_installation.remotePath)}"
          ' scrollback-links'
          " --api-socket '/tmp/herdr.sock'"
          " --socket '/tmp/herdr-client.sock'"
          " --pane 'w1:p2'"
          ' --protocol 22'
          ' --cols 120'
          " --window '120'"
          ' --timeout-ms 1500'
          " --restore-budget-ms '700'"
          " --max-output-bytes '60000'",
        );
      });

      test('可以传入多个（最多 3 个）--window', () async {
        final env = _Env();
        await env.executor.runHelper(
          _installation,
          subcommand: HerdrCaretHelperSubcommand.scrollbackLinks,
          apiSocket: '/tmp/herdr.sock',
          clientSocket: '/tmp/herdr-client.sock',
          paneId: 'w1:p2',
          cols: 120,
          preTimeoutArgs: const [
            ('--window', '120'),
            ('--window', '160'),
            ('--window', '200'),
          ],
          protocol: 22,
          timeout: const Duration(milliseconds: 3200),
        );
        expect(
          env.lastCommand,
          contains(
            " --window '120' --window '160' --window '200' --timeout-ms",
          ),
        );
      });
    },
  );

  group('helperTimeout 的独立性', () {
    test('省略 helperTimeout 时与 timeout 取值相同（既有兼容）', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p1',
        cols: 80,
        rows: 24,
        protocol: 17,
        timeout: const Duration(milliseconds: 1000),
      );
      expect(env.lastCommand, contains('--timeout-ms 1000'));
    });

    test('指定 helperTimeout 后与 SSH exec 的 timeout 相互独立', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        subcommand: HerdrCaretHelperSubcommand.scrollbackLinks,
        apiSocket: '/tmp/herdr.sock',
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p2',
        cols: 120,
        protocol: 22,
        // SSH exec 侧的 timeout（截断宽限）为 3200ms。
        timeout: const Duration(milliseconds: 3200),
        // helper 的 --timeout-ms 为 1500ms（获取预算）。
        helperTimeout: const Duration(milliseconds: 1500),
      );
      expect(env.lastCommand, contains('--timeout-ms 1500'));
      expect(env.lastCommand, isNot(contains('--timeout-ms 3200')));
    });
  });

  group('preTimeoutArgs / postTimeoutArgs 的 quote（由 executor 自行处理）', () {
    test('含空格、单引号、;、\$ 的值作为单个参数被 quote', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        subcommand: HerdrCaretHelperSubcommand.hyperlinks,
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p1',
        cols: 80,
        rows: 24,
        protocol: 17,
        timeout: const Duration(milliseconds: 1000),
        // 即使值包含特殊字符，executor 也会先做 shellQuote 再拼接。
        postTimeoutArgs: const [('--label', r"a b'c;d$e")],
      );
      expect(
        env.lastCommand,
        endsWith(
          "--timeout-ms 1000 --label ${HerdrCaretShellArgs.shellQuote(r"a b'c;d$e")}",
        ),
      );
      // 已加引号，因此作为单个 shell 参数传入（不会被拆词）。
      expect(env.lastCommand, contains("--label 'a b'\\''c;d\$e'"));
    });

    test('非法标志名（allow-list 外）以 invalidOutput 拒绝', () async {
      final env = _Env();
      await expectLater(
        env.executor.runHelper(
          _installation,
          subcommand: HerdrCaretHelperSubcommand.hyperlinks,
          clientSocket: '/tmp/herdr-client.sock',
          paneId: 'w1:p1',
          cols: 80,
          rows: 24,
          protocol: 17,
          timeout: const Duration(milliseconds: 1000),
          // 不以 `--` 开头、包含大写字母、包含空白的标志名都会被拒绝。
          postTimeoutArgs: const [('label', 'x')],
        ),
        throwsA(
          isA<HerdrCaretHelperException>().having(
            (e) => e.failure,
            'failure',
            HerdrCaretHelperFailure.invalidOutput,
          ),
        ),
      );
    });

    test('既有 caret 命令字符串逐字节不变（回归）', () async {
      final env = _Env();
      await env.executor.runHelper(
        _installation,
        clientSocket: '/tmp/herdr-client.sock',
        paneId: 'w1:p1',
        cols: 80,
        rows: 24,
        protocol: 17,
        timeout: const Duration(milliseconds: 1000),
      );
      expect(
        env.lastCommand,
        "${HerdrCaretShellArgs.shellQuote(_installation.remotePath)}"
        " --socket '/tmp/herdr-client.sock'"
        " --pane 'w1:p1'"
        ' --protocol 17'
        ' --cols 80'
        ' --rows 24'
        ' --timeout-ms 1000',
      );
    });
  });

  group('helperErrorKind 提取（herdr OSC 8 超链接'
      '实验功能：非 0 退出时的 stderr 分类）', () {
    Future<HerdrCaretHelperException> runAndCaptureFailure(
      _StderrInjectingSshClient ssh,
    ) async {
      final executor = HerdrCaretHelperExecutor(
        sshRunner: HerdrCaretSshRunner(ssh),
        manifest: _manifest,
      );
      try {
        await executor.runHelper(
          _installation,
          subcommand: HerdrCaretHelperSubcommand.scrollbackLinks,
          apiSocket: '/tmp/herdr.sock',
          clientSocket: '/tmp/herdr-client.sock',
          paneId: 'w1:p1',
          cols: 80,
          protocol: 22,
          timeout: const Duration(milliseconds: 3200),
          helperTimeout: const Duration(milliseconds: 1500),
        );
        fail('预期非零退出码却执行成功了');
      } on HerdrCaretHelperException catch (e) {
        return e;
      }
    }

    test('(a) 能从 busy JSON 中提取出 busy', () async {
      final ssh = _StderrInjectingSshClient(
        stderr: '{"error":"busy"}',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.failure, HerdrCaretHelperFailure.execFailed);
      expect(e.helperErrorKind, HerdrHelperErrorKind.busy);
    });

    test('(a) 能从 winsize_unavailable 的 JSON 中提取出 winsizeUnavailable'
        '（即通过 --api-socket 未能读取真实 pty 尺寸）', () async {
      final ssh = _StderrInjectingSshClient(
        stderr: '{"error":"winsize_unavailable"}',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.failure, HerdrCaretHelperFailure.execFailed);
      expect(e.helperErrorKind, HerdrHelperErrorKind.winsizeUnavailable);
    });

    test('(b) 未知的 kind 返回 null', () async {
      final ssh = _StderrInjectingSshClient(
        stderr: '{"error":"totally_unknown_kind"}',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.helperErrorKind, isNull);
    });

    test('(b) 非 JSON 的 stderr 返回 null', () async {
      final ssh = _StderrInjectingSshClient(
        stderr: 'panic: something broke',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.helperErrorKind, isNull);
    });

    test('(b) 超过 256 字节的 stderr 返回 null（内容也不写进 message）', () async {
      final longKind = 'x' * 300;
      final ssh = _StderrInjectingSshClient(
        stderr: '{"error":"$longKind"}',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.helperErrorKind, isNull);
      expect(e.message, isNot(contains(longKind)));
    });

    test('(b) 含 error 以外键的 JSON 返回 null', () async {
      final ssh = _StderrInjectingSshClient(
        stderr: '{"error":"busy","extra":"x"}',
        exitCode: 1,
      );
      final e = await runAndCaptureFailure(ssh);
      expect(e.helperErrorKind, isNull);
    });
  });
}

/// 向 [FakeSshClient.execWithExitCode] 的返回值注入固定的 stderr / exitCode
/// （共享测试辅助 `fake_ssh_client.dart` 没有 stderr 注入口，
/// 因此在本文件内用专用子类实现，不改动现有辅助类）。
class _StderrInjectingSshClient extends FakeSshClient {
  _StderrInjectingSshClient({required this.stderr, required this.exitCode}) {
    execOutputs['--pane'] = '{"ok":true}';
  }

  final String stderr;
  final int exitCode;

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    final base = await super.execWithExitCode(command, timeout: timeout);
    return (stdout: base.stdout, stderr: stderr, exitCode: exitCode);
  }
}
