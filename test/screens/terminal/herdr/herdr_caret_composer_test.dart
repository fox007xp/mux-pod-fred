/// HerdrCaretComposer.ensureStatus() 的测试（herdr OSC 8
/// 超链接实验功能、Herdr status 的 single-flight 共享）。
///
/// 用手写 fake（[FakeHerdrCaretHost]）实现 [HerdrCaretHost]，
/// SSH 执行用 [FakeSshClient] 观测。`refreshStatus` 在获取过程中发生重连时
/// 为确认不会写回旧 client 的 status，
/// 会引用 `_host.ref.read(sshProvider.notifier).client`。
/// 因此 `ref` 需要真实的 [WidgetRef]，通过 pump 一个最小 widget 获得
/// （使用 `testWidgets`。其余字段仍是手写 fake）。
library;

import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/herdr/herdr_caret.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_ssh_client.dart';
import '../../../helpers/fake_ssh_notifier.dart';

import '../helpers/herdr_caret_composer_fakes.dart';

// 实测: server 运行时的 `herdr status --json`（与 herdr_adapter_status_test.dart
// 的 kStatusOk 相同）。
const _kStatusOk =
    '{"client":{"version":"0.7.5","protocol":17},"server":{"status":"running",'
    '"running":true,"version":"0.7.5","protocol":17,"compatible":true,'
    '"socket":"/tmp/herdr.sock"},"update":{}}';

void main() {
  group('HerdrCaretComposer.ensureStatus', () {
    testWidgets('已取得 caretStatus 时立即返回（不执行 SSH）', (tester) async {
      final ssh = FakeSshClient();
      ssh.execOutputs['herdr status --json'] = _kStatusOk;
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.caretStatusValue = const HerdrStatus(serverProtocol: 17);
      final composer = HerdrCaretComposer(host);

      final status = await composer.ensureStatus(ssh);

      expect(status.serverProtocol, 17);
      expect(
        ssh.execCommands.any((c) => c.contains('herdr status')),
        isFalse,
        reason: '已取得时 status 获取的 SSH 应为 0 次',
      );
    });

    testWidgets('未取得时只用 SSH 获取 1 次，并写入 host.caretStatus', (tester) async {
      final ssh = FakeSshClient();
      ssh.execOutputs['herdr status --json'] = _kStatusOk;
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);

      final status = await composer.ensureStatus(ssh);

      expect(status.serverProtocol, 17);
      expect(host.caretStatusValue?.serverProtocol, 17);
      expect(
        ssh.execCommands.where((c) => c.contains('herdr status')).length,
        1,
      );
    });

    testWidgets('同时调用的 ensureStatus 通过 single-flight 合并为 1 次', (tester) async {
      final ssh = FakeSshClient();
      ssh.execOutputs['herdr status --json'] = _kStatusOk;
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);

      final futures = [
        composer.ensureStatus(ssh),
        composer.ensureStatus(ssh),
        composer.ensureStatus(ssh),
      ];
      final results = await Future.wait(futures);

      for (final status in results) {
        expect(status.serverProtocol, 17);
      }
      expect(
        ssh.execCommands.where((c) => c.contains('herdr status')).length,
        1,
        reason: '并发调用应通过 single-flight 合并为 1 次 SSH 执行',
      );
    });

    testWidgets('获取失败时返回默认值（const HerdrStatus()）（不 throw）', (tester) async {
      final ssh = FakeSshClient();
      ssh.execExceptions['herdr status --json'] = Exception('boom');
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);

      final status = await composer.ensureStatus(ssh);

      expect(status, const HerdrStatus());
      expect(host.caretStatusValue, isNull);
    });

    testWidgets('获取完成后 in-flight 字段自动清空，下次再执行 1 次', (tester) async {
      final ssh = FakeSshClient();
      ssh.execExceptions['herdr status --json'] = Exception('boom');
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);

      // 第 1 次: 失败并返回默认值。host.caretStatus 保持未设置。
      await composer.ensureStatus(ssh);
      expect(
        ssh.execCommands.where((c) => c.contains('herdr status')).length,
        1,
      );

      // 由于 in-flight 已自动清空，第 2 次会重新执行 SSH
      // （不能合流到上一个 future 而变成 0 次）。
      await composer.ensureStatus(ssh);
      expect(
        ssh.execCommands.where((c) => c.contains('herdr status')).length,
        2,
      );
    });

    testWidgets('重连导致 client 被替换后完成的获取，不会写回旧 client 的 '
        'status', (tester) async {
      final oldClient = FakeSshClient();
      oldClient.execOutputs['herdr status --json'] = _kStatusOk;
      final ref = await pumpRefFor(tester, oldClient);
      final host = FakeHerdrCaretHost(ref: ref);
      final composer = HerdrCaretComposer(host);

      // 在 refreshStatus 用 oldClient fetch 期间，让"当前" client
      // 变成被替换成另一个 client 的状态（直接改写 sshProvider.notifier 的
      // client。fetch 本身仍以 oldClient 参数执行）。
      final notifier = ref.read(sshProvider.notifier) as FakeSshNotifier;
      final newClient = FakeSshClient();
      notifier.client = newClient;

      // 把 oldClient 作为参数传入 fetch（内部在 fetch 完成后
      // 与“当前 client”= newClient 比对，不一致则不写回）。
      await composer.ensureStatus(oldClient);

      expect(
        host.caretStatusValue,
        isNull,
        reason: '获取完成时若与当前 client 不一致，则不写回 caretStatus',
      );
    });
  });

  group('HerdrCaretComposer.ensureInstaller（helper installer '
      '的共享）', () {
    testWidgets('第 1 次构建并返回 installer，第 2 次返回同一实例（memo）', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);
      final manifest = testManifest();

      final installer1 = await composer.ensureInstaller(ssh, manifest);
      final installer2 = await composer.ensureInstaller(ssh, manifest);

      expect(
        identical(installer1, installer2),
        isTrue,
        reason: 'caret 与 hyperlink 读取应共享同一个 installer 实例',
      );
    });

    testWidgets('同时调用的 ensureInstaller 通过 single-flight 合并为一次构建', (
      tester,
    ) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      final composer = HerdrCaretComposer(host);
      final manifest = testManifest();

      final futures = [
        composer.ensureInstaller(ssh, manifest),
        composer.ensureInstaller(ssh, manifest),
        composer.ensureInstaller(ssh, manifest),
      ];
      final results = await Future.wait(futures);

      expect(identical(results[0], results[1]), isTrue);
      expect(identical(results[0], results[2]), isTrue);
    });

    testWidgets('换另一个 SshClient（相当于重连）时不复用 memo，重新构建 installer（'
        '按连接维度 memoize）', (tester) async {
      final ssh1 = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh1));
      final composer = HerdrCaretComposer(host);
      final manifest = testManifest();

      final installer1 = await composer.ensureInstaller(ssh1, manifest);

      // 相当于重连: 用新的 SshClient 调用。
      final ssh2 = FakeSshClient();
      final installer2 = await composer.ensureInstaller(ssh2, manifest);

      expect(
        identical(installer1, installer2),
        isFalse,
        reason: '不应复用绑定到旧 client 的 installer',
      );

      // 因为是单 slot 的 memo，把 client 换回 ssh1 时会重新构建
      // （并不是一直缓存着 ssh1 用的 installer）。
      final installer1Again = await composer.ensureInstaller(ssh1, manifest);
      expect(identical(installer1Again, installer1), isFalse);
      expect(identical(installer1Again, installer2), isFalse);
    });

    testWidgets('重连后旧 installer 不会返回给 caret 用或 hyperlink 用（'
        'caret（setupProduction）与 hyperlink（setupHyperlinkProduction）'
        '都只经过本方法这一个入口（herdr_caret.dart 的 '
        'setupProduction/setupHyperlinkProduction），因此在这里验证“同一 client 则共享、'
        '不同 client 则重建”即可说明该行为会传播到两个调用方）', (tester) async {
      final ssh1 = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh1));
      final composer = HerdrCaretComposer(host);
      final manifest = testManifest();

      // 模拟 caret 侧与 hyperlink 侧各自的调用（同一个 client）。
      final caretSideBefore = await composer.ensureInstaller(ssh1, manifest);
      final hyperlinkSideBefore = await composer.ensureInstaller(
        ssh1,
        manifest,
      );
      expect(
        identical(caretSideBefore, hyperlinkSideBefore),
        isTrue,
        reason: '重连前 caret/hyperlink 共享同一实例',
      );

      // 相当于重连。
      final ssh2 = FakeSshClient();
      final caretSideAfter = await composer.ensureInstaller(ssh2, manifest);
      final hyperlinkSideAfter = await composer.ensureInstaller(ssh2, manifest);

      expect(
        identical(caretSideAfter, hyperlinkSideAfter),
        isTrue,
        reason: '重连后 caret/hyperlink 共享新的 installer',
      );
      expect(
        identical(caretSideAfter, caretSideBefore),
        isFalse,
        reason: '旧 installer 不应返回给 caret 侧',
      );
      expect(
        identical(hyperlinkSideAfter, caretSideBefore),
        isFalse,
        reason: '旧 installer 不应返回给 hyperlink 侧',
      );
    });
  });
}
