// P5: downloadProvider 测试（拆分与职责: 初始状态、冲突检测、overwrite/rename/skip、重复目标的自动重命名）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/services/sftp/overwrite_choice.dart';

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
    test('初始状态: idle、items 为空、派生值为 0/null', () {
      final container = makeDownloadProviderContainer(
        sshClient: FakeSshClient(),
      );
      addTearDown(container.dispose);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.idle);
      expect(state.items, isEmpty);
      expect(state.collidingItems, isEmpty);
      expect(state.receivedBytes, 0);
      expect(state.totalBytes, 0);
      expect(state.completedCount, 0);
      expect(state.failedCount, 0);
      expect(state.skippedCount, 0);
      expect(state.fraction, isNull);
      expect(state.speedLabel, '');
    });

    test(
      '无冲突: downloading → completed、bytesReceived==size、不调用 sftp.close',
      () async {
        final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
        final sftp = TestSftpClient(
          contentsByPath: {'/remote/data.bin': content},
          emitChunkSize: 100,
        );
        final sshClient = FakeSshClient()..sftpClient = sftp;
        final container = makeDownloadProviderContainer(sshClient: sshClient);
        addTearDown(container.dispose);
        final notifier = container.read(downloadProvider.notifier);
        final dest = FakeDownloadDestination(tmp.path);

        await notifier.startDownloads([
          entry('/remote/data.bin', size: 300),
        ], dest);

        final state = container.read(downloadProvider);
        expect(state.phase, DownloadPhase.completed);
        expect(state.items, hasLength(1));
        expect(state.items[0].remotePath, '/remote/data.bin');
        // 批量的 localPath 是显示用 name（真实路径由 destination 管理）。
        expect(state.items[0].localPath, 'data.bin');
        expect(state.items[0].bytesReceived, 300);
        expect(state.items[0].isCompleted, isTrue);
        expect(state.items[0].isError, isFalse);
        expect(state.completedCount, 1);
        expect(state.failedCount, 0);
        expect(state.totalBytes, 300);
        expect(state.receivedBytes, 300);
        // 已逐次写入设备文件。
        expect(File('${tmp.path}/data.bin').readAsBytesSync(), content);
        // 预扫描调用 destination.exists（无冲突）。
        expect(dest.existsCalls, ['data.bin']);
        // open 以 overwrite:false（新建）只调用 1 次。
        expect(dest.openCalls, [('data.bin', false)]);
        // 队列结束时保存目标只被 dispose 1 次。
        expect(dest.disposeCalled, isTrue);
        // sftp.close() 禁止调用契约。
        expect(sftp.closeCalls, 0);
      },
    );

    test('冲突检测: 公开 awaitingOverwrite + collidingItems、未开始传输', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/data.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      // 预先创建同名文件（会被预扫描检测到）。
      final dest = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/data.bin').writeAsBytesSync([9, 9, 9, 9]);

      await container.read(downloadProvider.notifier).startDownloads([
        entry('/remote/data.bin'),
      ], dest);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.awaitingOverwrite);
      expect(state.collidingItems, hasLength(1));
      expect(state.collidingItems[0].localPath, 'data.bin');
      // 预扫描调用 destination.exists（有冲突、不开始传输）。
      expect(dest.existsCalls, ['data.bin']);
      expect(dest.openCalls, isEmpty);
      // 不开始传输（既有文件未变更）。
      expect(File('${tmp.path}/data.bin').readAsBytesSync(), [9, 9, 9, 9]);
      expect(sftp.closeCalls, 0);
    });

    test('overwrite 决定: 显式覆盖既有文件后 completed', () async {
      final content = Uint8List.fromList([1, 2, 3, 4, 5]);
      final sftp = TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final dest = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/data.bin').writeAsBytesSync([9, 9, 9, 9]);

      final notifier = container.read(downloadProvider.notifier);
      await notifier.startDownloads([entry('/remote/data.bin')], dest);
      expect(
        container.read(downloadProvider).phase,
        DownloadPhase.awaitingOverwrite,
      );

      await notifier.applyOverwriteDecisions({
        'data.bin': OverwriteChoice.overwrite,
      });

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].localPath, 'data.bin');
      // overwrite 决定 → overwrite:true 传递到 open（验证 overwrite 标志）。
      expect(state.items[0].overwrite, isTrue);
      expect(dest.openCalls, [('data.bin', true)]);
      // 用户显式覆盖后内容被替换。
      expect(File('${tmp.path}/data.bin').readAsBytesSync(), content);
      expect(state.completedCount, 1);
      expect(sftp.closeCalls, 0);
    });

    test('rename 决定: 用 _1 后缀取空闲文件名后 completed', () async {
      final content = Uint8List.fromList([1, 2, 3, 4, 5]);
      final sftp = TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final dest = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/data.bin').writeAsBytesSync([9, 9, 9, 9]);
      // data_1.bin 也已存在 → 编号为 data_2.bin。
      File('${tmp.path}/data_1.bin').writeAsBytesSync([1]);

      final notifier = container.read(downloadProvider.notifier);
      await notifier.startDownloads([entry('/remote/data.bin')], dest);
      expect(
        container.read(downloadProvider).phase,
        DownloadPhase.awaitingOverwrite,
      );

      await notifier.applyOverwriteDecisions({
        'data.bin': OverwriteChoice.rename,
      });

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].localPath, 'data_2.bin');
      // rename 决定 → _firstAvailableName 用 destination.exists 查找空闲名
      // （data.bin: 预扫描 → data_1.bin: 已存在 → data_2.bin: 空闲）。
      expect(dest.existsCalls, ['data.bin', 'data_1.bin', 'data_2.bin']);
      // 为确保使用决定的文件名，以 overwrite:true 调用 open。
      expect(state.items[0].overwrite, isTrue);
      expect(dest.openCalls, [('data_2.bin', true)]);
      expect(File('${tmp.path}/data_2.bin').readAsBytesSync(), content);
      // 原文件不被修改。
      expect(File('${tmp.path}/data.bin').readAsBytesSync(), [9, 9, 9, 9]);
      expect(sftp.closeCalls, 0);
    });

    test('skip 决定: isSkipped、skippedCount==1、从队列中排除（不创建文件）', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/data.bin': Uint8List.fromList([1, 2, 3]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final dest = FakeDownloadDestination(tmp.path);
      File('${tmp.path}/data.bin').writeAsBytesSync([9, 9, 9, 9]);

      final notifier = container.read(downloadProvider.notifier);
      await notifier.startDownloads([entry('/remote/data.bin')], dest);
      expect(
        container.read(downloadProvider).phase,
        DownloadPhase.awaitingOverwrite,
      );

      await notifier.applyOverwriteDecisions({
        'data.bin': OverwriteChoice.skip,
      });

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].isSkipped, isTrue);
      expect(state.skippedCount, 1);
      expect(state.completedCount, 0);
      // 被跳过的不调用 open（从队列中排除）。
      expect(dest.openCalls, isEmpty);
      // 既有文件未变更（不执行下载）。
      expect(File('${tmp.path}/data.bin').readAsBytesSync(), [9, 9, 9, 9]);
      expect(sftp.closeCalls, 0);
    });

    test('同一批次内的重复目标: 自动重命名取安全侧（LOW#3）', () async {
      final sftp = TestSftpClient(
        contentsByPath: {
          '/dir1/x.bin': Uint8List.fromList([1, 2, 3]),
          '/dir2/x.bin': Uint8List.fromList([4, 5, 6]),
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);
      final dest = FakeDownloadDestination(tmp.path);

      await notifier.startDownloads([
        entry('/dir1/x.bin'),
        entry('/dir2/x.bin'),
      ], dest);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      // 第 2 个用 _1 后缀自动重命名（防止静默的 last-writer-wins）。
      expect(state.items[0].localPath, 'x.bin');
      expect(state.items[1].localPath, 'x_1.bin');
      expect(File('${tmp.path}/x.bin').readAsBytesSync(), [1, 2, 3]);
      expect(File('${tmp.path}/x_1.bin').readAsBytesSync(), [4, 5, 6]);
      expect(state.completedCount, 2);
      // open 顺序为 x.bin / x_1.bin（两者都是新建 overwrite:false）。
      expect(dest.openCalls, [('x.bin', false), ('x_1.bin', false)]);
      expect(sftp.closeCalls, 0);
    });
  });
}
