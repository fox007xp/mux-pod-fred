// P5: downloadProvider 测试（拆分、职责: SSH 断开、部分失败继续、断开×取消竞争、openSftp 失败）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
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
    test('SSH 断开: error + 部分删除 + 后续未执行（不覆盖为 cancelled）', () async {
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(
            List.generate(300, (i) => i % 256),
          ),
          '/remote/b.bin': Uint8List.fromList(List.generate(50, (i) => i)),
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
      final dest = FakeDownloadDestination(tmp.path);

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

      final downloadFuture = notifier.startDownloads([
        entry('/remote/a.bin'),
        entry('/remote/b.bin'),
      ], dest);
      await reached100.future;

      // 传输中 SSH 断开 → 令牌 cancel + phase=error（broadcast 投递为微任务）。
      sshClient.setConnected(SshConnectionState.disconnected);
      await pumpEventQueue();
      expect(container.read(downloadProvider).phase, DownloadPhase.error);
      gate.complete();
      await downloadFuture;

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.error);
      // 传输中的 a.bin 部分删除 + 后续 b.bin 未执行。
      expect(File('${tmp.path}/a.bin').existsSync(), isFalse);
      expect(File('${tmp.path}/b.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('顺序批量、部分失败继续 + 汇总（failed/completed、closeCalls==0）', () async {
      final contentB = Uint8List.fromList(List.generate(50, (i) => i));
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3, 4]),
          '/remote/b.bin': contentB,
        },
        failOpenFor: {'/remote/a.bin'}, // 第 1 件 open 失败
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);

      await notifier.startDownloads([
        entry('/remote/a.bin'),
        entry('/remote/b.bin'),
      ], dest);

      final state = container.read(downloadProvider);
      // 失败记录后继续，最终 phase=completed（errorItems>0）。
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].isError, isTrue);
      expect(state.items[0].errorMessage, isNotNull);
      expect(state.items[1].isCompleted, isTrue);
      expect(state.items[1].bytesReceived, 50);
      expect(state.failedCount, 1);
      expect(state.completedCount, 1);
      expect(state.skippedCount, 0);
      expect(state.errorMessage, isNotNull); // 有失败时的汇总报告
      // 第 2 件已正常写入、第 1 件无残留。
      expect(File('${tmp.path}/b.bin').readAsBytesSync(), contentB);
      expect(File('${tmp.path}/a.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('断开×取消竞争(a): cancel 先发生 → 保持 cancelled', () async {
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(List.generate(300, (i) => i)),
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

      final downloadFuture = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;

      // cancel 先行 → phase=cancelled。
      notifier.cancel();
      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      // 之后发生断开事件 → phase 守卫使其 no-op（不覆盖为 cancelled）。
      sshClient.setConnected(SshConnectionState.disconnected);
      gate.complete();
      await downloadFuture;

      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('断开×取消竞争(b): 断开先发生 → 保持 error', () async {
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(List.generate(300, (i) => i)),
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

      final downloadFuture = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;

      // 断开先发生 → phase=error + 令牌 cancel（broadcast 投递为微任务）。
      sshClient.setConnected(SshConnectionState.disconnected);
      await pumpEventQueue();
      expect(container.read(downloadProvider).phase, DownloadPhase.error);
      // 之后调用 cancel() → phase 守卫（非 downloading）使其 no-op。
      notifier.cancel();
      gate.complete();
      await downloadFuture;

      expect(container.read(downloadProvider).phase, DownloadPhase.error);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('openSftp 失败: 不抛异常且 phase=error（MEDIUM#2 回归）', () async {
      final sshClient = OpenSftpFailingSshClient();
      sshClient.sftpClient = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);

      // 按契约不抛异常（Future<void> 正常完成）。
      await notifier.startDownloads([entry('/remote/a.bin')], dest);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.error); // 不卡死（不停留在 downloading）。
      expect(state.errorMessage, isNotNull); // 反映到 state。
      // 即使走“在进入 finally 之前 return”的路径，保存位置也会被释放（M2）。
      expect(dest.disposeCalled, isTrue);
      expect(sshClient.sftpClient.closeCalls, 0);
    });
  });
}
