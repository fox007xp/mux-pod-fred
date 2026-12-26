// P5：downloadProvider 测试（拆分，职责：新旧批次并发时的保存目标 dispose、断连监听边界（M1/M2/M4））。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/services/sftp/overwrite_choice.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import 'helpers/download_provider_test_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final scope = DownloadProviderTmpScope();
  late Directory tmp;

  setUp(() {
    scope.setUp();
    tmp = scope.tmp;
  });
  tearDown(scope.tearDown);

  group('downloadProvider', () {
    test('M1：旧批次的 finally 不会 dispose 新批次的保存目标', () async {
      // 批次 A 传输中执行 cancel → 立即启动批次 B（新目标 destB）。在此窗口内
      // 批次 A 正在执行的下载抛出 TransferCancelledException 进入 finally
      // 触发，但因为操作的是快照而非共享字段，所以 destB 不会
      // 不会被误销毁（M1：从结构上防止跨批次误释放）。
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(
            List.generate(300, (i) => i % 256),
          ),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      final destA = FakeDownloadDestination(tmp.path);
      final reached100 = Completer<void>();
      final sub = container.listen<DownloadState>(downloadProvider, (
        prev,
        next,
      ) {
        if (!reached100.isCompleted &&
            next.items.isNotEmpty &&
            next.items[0].bytesReceived >= 100) {
          reached100.complete();
        }
      });

      // 批次 A：传输中（在第 1 块处等待门控）。
      final batchA = notifier.startDownloads([entry('/remote/a.bin')], destA);
      await reached100.future;

      // 取消 A → 立即开始批次 B（新保存目标 destB）。
      notifier.cancel();
      final destBDir = '${tmp.path}/b';
      Directory(destBDir).createSync();
      final destB = FakeDownloadDestination(destBDir);
      final batchB = notifier.startDownloads([entry('/remote/a.bin')], destB);

      // 等待批次 B 打开 sink 开始写入（同一门控等待 chunk1）。
      final opened = Stopwatch()..start();
      while (destB.openCalls.isEmpty) {
        if (opened.elapsed > const Duration(seconds: 5)) {
          fail('batch B did not open its destination');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await pumpEventQueue();
      // 旧批次 A 的 finally 此时还没执行，若它错误销毁了 destB
      // disposeCalled 置为 true（M1 的核心断言）。
      expect(destB.disposeCalled, isFalse);

      // 释放门控 → A 检测到取消进入 finally（销毁自身的 destA）。
      gate.complete();
      await batchA;
      await batchB;

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed); // B 正常完成。
      // B 的保存目标已完整写入（证明 A 的 finally 没有触碰 B 的保存目标）。
      expect(File('$destBDir/a.bin').lengthSync(), 300);
      // A 的保存目标由 A 自身的 finally 销毁（各 dispose 一次）。
      expect(destA.disposeCalled, isTrue);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('M4：旧批次的断连监听器不会把新批次 state 置为 error', () async {
      // 在取消后 ~ 旧批次 finally（sub.cancel 前）的窗口内新批次进入 downloading
      // 达到最大挂起状态时收到断连事件的场景。旧批次 A 的监听器（批次号不符）
      // 被世代守卫忽略，只有新批次 B 的监听器写入 phase=error 及对应令牌状态
      // 进行 cancel（M4）。旧 Bug 中 A 的监听器只写入 phase=error 而让 B
      // 取消令牌仍有效，且 B 正常跑完恢复到 completed。
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(
            List.generate(300, (i) => i % 256),
          ),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      final reached100 = Completer<void>();
      final sub = container.listen<DownloadState>(downloadProvider, (
        prev,
        next,
      ) {
        if (!reached100.isCompleted &&
            next.items.isNotEmpty &&
            next.items[0].bytesReceived >= 100) {
          reached100.complete();
        }
      });

      // 批次 A：传输中（在第 1 块处等待门控）。
      final batchA = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;
      notifier.cancel();

      // 批次 B 已启动（进入 downloading 且 sink 已打开）。
      final destBDir = '${tmp.path}/b';
      Directory(destBDir).createSync();
      final destB = FakeDownloadDestination(destBDir);
      final batchB = notifier.startDownloads([entry('/remote/a.bin')], destB);

      final opened = Stopwatch()..start();
      while (container.read(downloadProvider).phase !=
              DownloadPhase.downloading ||
          destB.openCalls.isEmpty) {
        if (opened.elapsed > const Duration(seconds: 5)) {
          fail('batch B did not reach downloading');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      // 在此窗口内触发断连事件 → 新旧两个监听器都会触发，但 A 被世代守卫忽略。
      sshClient.setConnected(SshConnectionState.disconnected);
      await pumpEventQueue();
      expect(container.read(downloadProvider).phase, DownloadPhase.error);

      gate.complete();
      await batchA;
      await batchB;

      final state = container.read(downloadProvider);
      // B 的监听器已将 B 令牌 cancel，因此最终保持 error
      // （旧 Bug 表现：B 先被 A 误写为 error，随后 B 跑完又变成 completed）。
      expect(state.phase, DownloadPhase.error);
      expect(state.items[0].isError, isFalse); // 尚未完成传输（不受干扰）。
      // B 的部分文件已由服务层 deletePartial 删除。
      expect(File('$destBDir/a.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('M2：SSH 未连接走 error 返回时保存目标也会 dispose', () async {
      final sshClient = FakeSshClient()
        ..state = SshConnectionState.disconnected; // 未连接（isConnected false）。
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);

      await notifier.startDownloads([entry('/remote/a.bin')], dest);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.error);
      // 即使选择器已调用 iOS startScope，提前返回路径也会释放 scope（M2）。
      expect(dest.disposeCalled, isTrue);
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    test('M2：awaitingOverwrite 期间 SSH 断开 → error + dispose 保存目标', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/a.bin').writeAsBytesSync([9, 9, 9, 9]); // 存在冲突。

      await notifier.startDownloads([entry('/remote/a.bin')], dest);
      expect(
        container.read(downloadProvider).phase,
        DownloadPhase.awaitingOverwrite,
      );

      // 断开连接（isConnected false）时 applyOverwriteDecisions 走 error 返回。
      sshClient.setConnected(SshConnectionState.disconnected);
      await notifier.applyOverwriteDecisions({
        'a.bin': OverwriteChoice.overwrite,
      });

      expect(container.read(downloadProvider).phase, DownloadPhase.error);
      // 已配置的保存目标（iOS 目录权限 scope）会被释放（M2）。
      expect(dest.disposeCalled, isTrue);
      // 不会开始传输（已存在文件保持原样不变）。
      expect(File('${tmp.path}/a.bin').readAsBytesSync(), [9, 9, 9, 9]);
      expect(sftp.closeCalls, 0);
    });

    test('M2：awaitingOverwrite 期间开始新批次会 dispose 旧保存目标并替换', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final destOld = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/a.bin').writeAsBytesSync([9, 9, 9, 9]); // 存在冲突。

      await notifier.startDownloads([entry('/remote/a.bin')], destOld);
      expect(
        container.read(downloadProvider).phase,
        DownloadPhase.awaitingOverwrite,
      );

      // 在仍为 awaitingOverwrite 时启动新批次 → dispose 旧保存目标并替换（M2）。
      final destNewDir = '${tmp.path}/new';
      Directory(destNewDir).createSync();
      final destNew = FakeDownloadDestination(destNewDir);
      await notifier.startDownloads([entry('/remote/a.bin')], destNew);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      // 旧保存目标（如 iOS 目录权限）已释放，新批次正常结束（新侧也会 dispose）。
      expect(destOld.disposeCalled, isTrue);
      expect(destNew.disposeCalled, isTrue);
      expect(File('$destNewDir/a.bin').readAsBytesSync(), [1, 2, 3]);
      expect(sftp.closeCalls, 0);
    });
  });
}
