// P5: downloadProvider 测试（按职责拆分：startSingleTmpDownload 的 tmp→Save-As 单流程）。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';

import 'helpers/download_provider_test_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final scope = DownloadProviderTmpScope();
  late String appTmp;

  setUp(() {
    scope.setUp();
    appTmp = scope.appTmp;
  });
  tearDown(scope.tearDown);

  group('downloadProvider.single（startSingleTmpDownload：tmp→Save-As）', () {
    test('tmpDL 成功 → export 成功: completed + localPath 更新 + tmp 削除', () async {
      final content = Uint8List.fromList([1, 2, 3]);
      final sftp = TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final exporter = FakeSaveAsExporter(result: 'Download/data.bin');
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        exporter: exporter,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      await notifier.startSingleTmpDownload(entry('/remote/data.bin'));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items, hasLength(1));
      expect(state.items[0].isCompleted, isTrue);
      expect(state.items[0].isError, isFalse);
      // localPath 更新为 Save-As 返回的路径。
      expect(state.items[0].localPath, 'Download/data.bin');
      // export 只用 tmp 真实路径调用一次（tmp 区域始终按 `_1` 编号
      // 以避免覆盖残留文件，见 `_firstAvailablePath`）。
      expect(exporter.calls, ['$appTmp/sftp_download/data_1.bin']);
      // export 后 tmp 文件会被删除。
      expect(File('$appTmp/sftp_download/data_1.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('export 取消（null）：cancelled + 删除 tmp', () async {
      final content = Uint8List.fromList([1, 2, 3]);
      final sftp = TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final exporter = FakeSaveAsExporter(result: null); // Save-As 取消。
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        exporter: exporter,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      await notifier.startSingleTmpDownload(entry('/remote/data.bin'));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.cancelled);
      // localPath 保持为 tmp 路径（传输已中断并确定）。
      expect(state.items[0].localPath, '$appTmp/sftp_download/data_1.bin');
      expect(File('$appTmp/sftp_download/data_1.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('export throw: error + tmp 削除', () async {
      final content = Uint8List.fromList([1, 2, 3]);
      final sftp = TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final exporter = FakeSaveAsExporter(
        error: const FileSystemException('save failed'),
      );
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        exporter: exporter,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      await notifier.startSingleTmpDownload(entry('/remote/data.bin'));

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.error);
      expect(state.errorMessage, isNotNull);
      expect(exporter.calls, ['$appTmp/sftp_download/data_1.bin']);
      // 失败时也会尽力删除 tmp 残留文件。
      expect(File('$appTmp/sftp_download/data_1.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('下载失败：不执行 export 并删除 tmp', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/data.bin': Uint8List.fromList([1, 2, 3]),
        },
        failOpenFor: {'/remote/data.bin'}, // 传输本身失败。
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final exporter = FakeSaveAsExporter(result: 'Download/data.bin');
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        exporter: exporter,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      await notifier.startSingleTmpDownload(entry('/remote/data.bin'));

      final state = container.read(downloadProvider);
      expect(state.items[0].isError, isTrue);
      // M3：单批次下 _runQueue 不发布中间 completed，因此传输失败
      // 作为最终结果（error）由 startSingleTmpDownload 统一汇总。
      expect(state.phase, DownloadPhase.error);
      expect(state.errorMessage, isNotNull);
      // 失败时不进入 Save-As 导出步骤。
      expect(exporter.calls, isEmpty);
      expect(File('$appTmp/sftp_download/data_1.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('单个下载：进度（100ms 节流）与完成通知被记录', () async {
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
      final exporter = FakeSaveAsExporter(result: 'Download/s.bin');
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        clock: () => now,
        notificationService: notification,
        exporter: exporter,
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
      final downloadFuture = notifier.startSingleTmpDownload(
        entry('/remote/s.bin', size: 200),
      );
      await reached100.future;
      expect(container.read(downloadProvider).phase, DownloadPhase.downloading);

      now = now.add(const Duration(milliseconds: 200));
      gate.complete();
      await downloadFuture;

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].localPath, 'Download/s.bin');
      // 完成汇总通知（成功 1 / 失败 0 / 跳过 0）被记录。
      final texts = notification.updateCalls.map((c) => c.text ?? '').toList();
      expect(texts.last, contains('1 succeeded'));
      expect(sftp.closeCalls, 0);
      sub.close();
    });

    test('M3：单流程不发布中间 completed，而是 downloading→exporting→completed', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/data.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final notification = FakeSshForegroundTaskService();
      final exporter = GatedSaveAsExporter(
        result: 'Download/data.bin',
        started: Completer<void>(),
        release: Completer<void>(),
      );
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        notificationService: notification,
        exporter: exporter,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      final phases = <DownloadPhase>[];
      final sub = container.listen<DownloadState>(downloadProvider, (
        prev,
        next,
      ) {
        if (prev?.phase != next.phase) phases.add(next.phase);
      });
      final downloadFuture = notifier.startSingleTmpDownload(
        entry('/remote/data.bin'),
      );

      // 传输完成后、export 未返回时：应处于 exporting（等待 Save-As）状态。
      await exporter.started.future;
      await pumpEventQueue();
      final during = container.read(downloadProvider);
      expect(during.phase, DownloadPhase.exporting);
      // 未发生中间 completed 发布或完成通知（M3）。
      expect(phases.contains(DownloadPhase.completed), isFalse);
      expect(
        notification.updateCalls
            .map((c) => c.text ?? '')
            .where((t) => t.contains('succeeded')),
        isEmpty,
      );

      exporter.release.complete();
      await downloadFuture;

      final done = container.read(downloadProvider);
      expect(done.phase, DownloadPhase.completed);
      expect(done.items[0].localPath, 'Download/data.bin');
      // 状态只按 downloading → exporting → completed 流转一轮（无中间 completed）。
      expect(phases, [
        DownloadPhase.downloading,
        DownloadPhase.exporting,
        DownloadPhase.completed,
      ]);
      // 完成通知只发送一次（不重复发送 notifDownloadComplete，M3）。
      final texts = notification.updateCalls.map((c) => c.text ?? '').toList();
      expect(texts.where((t) => t.contains('succeeded')).length, 1);
      expect(sftp.closeCalls, 0);
      sub.close();
    });
  });
}
