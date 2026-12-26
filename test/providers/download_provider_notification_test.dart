// P5：downloadProvider 测试（拆分，职责：TransferNotificationService 联动（进度/完成/取消/失败/未启动/抛错））。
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
    test('通知：进度（100ms 节流同步）与完成摘要记入 updateCalls', () async {
      var now = DateTime(2026, 1, 1);
      final gate = Completer<void>();
      final notification = FakeSshForegroundTaskService();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/s.bin': Uint8List.fromList(List.generate(200, (i) => i)),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        clock: () => now,
        notificationService: notification,
      );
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
        entry('/remote/s.bin', size: 200),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;
      // 第 1 次 publish（第 1 次进度通知）已被记录。
      expect(notification.updateCalls, isNotEmpty);
      expect(notification.updateCalls.first.text, contains('Downloading'));

      now = now.add(const Duration(milliseconds: 200));
      gate.complete();
      await downloadFuture;
      await pumpEventQueue();

      final texts = notification.updateCalls.map((c) => c.text ?? '').toList();
      expect(texts.any((t) => t.contains('Downloading')), isTrue);
      // 最后记录一次完成汇总（成功 a / 失败 b / 跳过 c）。
      expect(texts.last, contains('Download complete'));
      // 传输进行中不停止前台服务。
      expect(notification.stopCalls, 0);
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('通知：取消时记录取消文案', () async {
      final gate = Completer<void>();
      final notification = FakeSshForegroundTaskService();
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
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        notificationService: notification,
      );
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
      await pumpEventQueue(); // 取消通知（fire-and-forget）的状态同步。
      expect(notification.updateCalls, isNotEmpty);
      expect(
        notification.updateCalls.last.text,
        contains('Download cancelled'),
      );
      gate.complete();
      await downloadFuture;
      expect(notification.stopCalls, 0);
      sub.close();
    });

    test('通知：SSH 断开时记录失败文案', () async {
      final gate = Completer<void>();
      final notification = FakeSshForegroundTaskService();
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
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        notificationService: notification,
      );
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

      sshClient.setConnected(SshConnectionState.disconnected);
      await pumpEventQueue(); // 失败通知的状态更新。
      expect(notification.updateCalls, isNotEmpty);
      expect(notification.updateCalls.last.text, contains('Download failed'));

      gate.complete();
      await downloadFuture;
      expect(notification.stopCalls, 0);
      sub.close();
    });

    test('通知：服务未启动（serviceRunning=false）时 no-op 并继续传输', () async {
      final notification = FakeSshForegroundTaskService()
        ..serviceRunning = false;
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        notificationService: notification,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      await notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed); // 文件传输正常完成。
      expect(state.items[0].isCompleted, isTrue);
      expect(File('${tmp.path}/a.bin').readAsBytesSync(), [1, 2, 3]);
      // 服务未启动时不记录通知（no-op）。
      expect(notification.updateCalls, isEmpty);
      expect(notification.stopCalls, 0);
      expect(sftp.closeCalls, 0);
    });

    test('通知：更新抛错（throwOnUpdate）时传输仍正常完成（吞掉异常）', () async {
      final notification = FakeSshForegroundTaskService()..throwOnUpdate = true;
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/a.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        notificationService: notification,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      // 不向 UI 抛异常而正常结束（在 _notify 内部捕获忽略）。
      await notifier.startDownloads([
        entry('/remote/a.bin'),
      ], FakeDownloadDestination(tmp.path));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(File('${tmp.path}/a.bin').readAsBytesSync(), [1, 2, 3]);
      expect(notification.updateCalls, isEmpty); // 在抛出前失败所以没有记录。
      expect(notification.stopCalls, 0);
      expect(sftp.closeCalls, 0);
    });
  });
}
