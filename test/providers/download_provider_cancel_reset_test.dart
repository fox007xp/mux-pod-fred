// P5: downloadProvider 测试（拆分、职责: 取消、重置、传输重新开始的幂等性与 abort 安全性）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';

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
    test('cancel: 幂等、后续队列未执行、部分删除、不调用 sftp.close', () async {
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
          // 在 a.bin 的第 2 个分块 emit 之前等待（直到取消）。
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);

      // 检测到第 1 个分块（100B）已反映到 state。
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

      notifier.cancel();
      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      notifier.cancel(); // 幂等（重复调用 no-op、phase 不变）
      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      gate.complete();
      await downloadFuture;

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.cancelled);
      // 后续队列（b.bin）未执行: 文件未创建。
      expect(File('${tmp.path}/b.bin').existsSync(), isFalse);
      // 传输中的 a.bin 部分文件已由服务侧删除。
      expect(File('${tmp.path}/a.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('取消后重新开始: 用新令牌正常完成（无令牌重入 bug）', () async {
      var holdGate = true;
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList(
            List.generate(300, (i) => i % 256),
          ),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (holdGate && i == 1) await gate.future;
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

      // 第 1 次: 中途取消。
      final first = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;
      notifier.cancel();
      gate.complete();
      await first;
      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);

      // 第 2 次: 释放闸门（用新令牌重新开始）→ 正常完成。
      holdGate = false;
      await notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].isCompleted, isTrue);
      expect(state.items[0].bytesReceived, 300);
      expect(File('${tmp.path}/a.bin').readAsBytesSync(), hasLength(300));
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('reset: completed → idle、清空 items、可重新开始', () async {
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
      await notifier.startDownloads([entry('/remote/a.bin')], dest);
      expect(container.read(downloadProvider).phase, DownloadPhase.completed);

      notifier.reset();
      final idle = container.read(downloadProvider);
      expect(idle.phase, DownloadPhase.idle);
      expect(idle.items, isEmpty);
      expect(idle.speedLabel, '');
      expect(idle.errorMessage, isNull);

      // reset 之后可以重新开始（新令牌、新批次、另一个保存位置）。
      // 为避免第 1 次已写入的 a.bin 与预扫描冲突，使用另一个目录。
      final againDir = '${tmp.path}/again';
      Directory(againDir).createSync();
      await notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(againDir));
      expect(container.read(downloadProvider).phase, DownloadPhase.completed);
      expect(File('$againDir/a.bin').readAsBytesSync(), [1, 2, 3]);
      expect(sftp.closeCalls, 0);
    });

    test('reset: cancel 之后也回到 idle（取消→重置的合理流程）', () async {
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
      final downloadFuture = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;

      notifier.cancel();
      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      notifier.reset(); // cancel 之后的 reset（UI 的合理流程）。
      expect(container.read(downloadProvider).phase, DownloadPhase.idle);
      expect(container.read(downloadProvider).items, isEmpty);

      gate.complete();
      await downloadFuture; // 无异常地安全完成。
      expect(container.read(downloadProvider).phase, DownloadPhase.idle);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('传输中 reset: 不崩溃且队列安全 abort（HIGH#1 回归）', () async {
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
      final downloadFuture = notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;

      // 传输中 reset（批次失效）→ 队列安全 abort。
      notifier.reset();
      expect(container.read(downloadProvider).phase, DownloadPhase.idle);
      expect(container.read(downloadProvider).items, isEmpty);

      gate.complete();
      // 不抛异常（RangeError/TypeError）地完成（HIGH#1 回归）。
      await downloadFuture;
      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.idle);
      expect(state.items, isEmpty);
      // 因为 reset 已取消令牌，传输中的部分会被部分删除。
      expect(File('${tmp.path}/a.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      sub.close();
    });
  });
}
