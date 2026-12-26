import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/services/download/file_destination.dart';
import '../../helpers/fake_ssh_client.dart';
import 'helpers/download_flow_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String appDocs;

  /// 单文件（tmp→Save-As）流程使用的 getTemporaryDirectory 返回值。
  late String appTmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('file_browser_dl_');
    appDocs = '${tmp.path}/docs';
    appTmp = '${tmp.path}/app_tmp';
    registerPathProviderChannel(appDocs, appTmp);
  });

  tearDown(() {
    unregisterPathProviderChannel();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 删除失败不在验证范围内。
    }
  });

  group('文件浏览器 批量下载链路（OS 文件夹选择器）', () {
    testWidgets('批量下载: 依次传输到 FakePicker 的保存位置并完成，生成 2 个文件', (tester) async {
      Directory('$appDocs/downloads').createSync(recursive: true);
      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {
            '/home/user/a.pdf': content,
            '/home/user/b.pdf': content,
          },
        );
      final picker = FakeBatchDestinationPicker(
        result: FileDestination('$appDocs/downloads'),
      );
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('a.pdf'), downloadEntry('b.pdf')],
        appDocs: appDocs,
        picker: picker,
      );

      // 选择模式 → 选中 2 项 → 批量下载。
      await tester.longPress(find.text('a.pdf'));
      await tester.pump();
      await tester.tap(find.text('b.pdf'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Batch download'));
      await tester.pump();
      await settleTransfer(tester, container);
      await tester.pumpAndSettle(); // 确认进度弹窗自动关闭后的状态

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.completedCount, 2);
      expect(state.failedCount, 0);
      // 选择器只被调用 1 次，并写入所选保存位置。
      expect(picker.pickCalls, 1);
      expect(File('$appDocs/downloads/a.pdf').existsSync(), isTrue);
      expect(File('$appDocs/downloads/b.pdf').existsSync(), isTrue);
      // 不调用 SftpClient.close()（防止通道耗尽，closeCalls==0）
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('批量下载: 取消保存位置选择器（null）→ 保持 idle、传输未开始', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {
            '/home/user/a.pdf': Uint8List.fromList([1, 2, 3]),
            '/home/user/b.pdf': Uint8List.fromList([4, 5, 6]),
          },
        );
      final picker = FakeBatchDestinationPicker(result: null); // 取消。
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('a.pdf'), downloadEntry('b.pdf')],
        appDocs: appDocs,
        picker: picker,
      );

      await tester.longPress(find.text('a.pdf'));
      await tester.pump();
      await tester.tap(find.text('b.pdf'));
      await tester.pump();

      await tester.tap(find.byTooltip('Batch download'));
      await tester.pumpAndSettle();

      // 取消保存位置时保持 idle（传输不开始）。
      expect(picker.pickCalls, 1);
      expect(container.read(downloadProvider).phase, DownloadPhase.idle);
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('批量下载: 检测到冲突 → 基础对话框 → 选择 Overwrite 后传输', (tester) async {
      // 事先放置冲突文件（旧内容 500B）。
      Directory('$appDocs/downloads').createSync(recursive: true);
      File('$appDocs/downloads/a.pdf').writeAsStringSync('old-content');

      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {'/home/user/a.pdf': content},
        );
      final picker = FakeBatchDestinationPicker(
        result: FileDestination('$appDocs/downloads'),
      );
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('a.pdf')],
        appDocs: appDocs,
        picker: picker,
      );

      await tester.longPress(find.text('a.pdf'));
      await tester.pump();
      await tester.tap(find.byTooltip('Batch download'));
      await tester.pump();

      // 预扫描（destination.exists）是真实 IO，所以用 runAsync 推进，
      // 直到 awaitingOverwrite → 显示基础对话框。
      await waitUntil(
        tester,
        container,
        () =>
            container.read(downloadProvider).phase ==
            DownloadPhase.awaitingOverwrite,
      );
      await waitForText(tester, 'File already exists');

      // 选择 Overwrite（开始传输；进度弹窗有动画，
      // 所以不用 pumpAndSettle，而用 pump + runAsync 推进到完成）。
      await tester.tap(find.text('Overwrite'));
      await tester.pump();

      await settleTransfer(tester, container);
      expect(container.read(downloadProvider).phase, DownloadPhase.completed);
      expect(container.read(downloadProvider).completedCount, 1);
      // 已被覆盖（新内容 300B）。
      final saved = File('$appDocs/downloads/a.pdf');
      expect(saved.existsSync(), isTrue);
      expect(saved.lengthSync(), 300);
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('批量下载: 用 applyToAll 把同一决定应用到其余冲突（listen 链路）', (tester) async {
      // 2 件衝突（a.pdf / b.pdf）。
      Directory('$appDocs/downloads').createSync(recursive: true);
      File('$appDocs/downloads/a.pdf').writeAsStringSync('old-a');
      File('$appDocs/downloads/b.pdf').writeAsStringSync('old-b');

      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {
            '/home/user/a.pdf': content,
            '/home/user/b.pdf': content,
          },
        );
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('a.pdf'), downloadEntry('b.pdf')],
        appDocs: appDocs,
      );

      // UI 菜单只有单个入口，所以改为验证 listen 链路（_downloadFlowSub），
      // 直接启动 startDownloads（批量）。
      final started = container.read(downloadProvider.notifier);
      started.startDownloads([
        downloadEntry('a.pdf'),
        downloadEntry('b.pdf'),
      ], FileDestination('$appDocs/downloads'));

      // 预扫描（destination.exists）是真实 IO，所以用 runAsync 推进，
      // 直到 awaitingOverwrite → 显示基础对话框。
      await waitUntil(
        tester,
        container,
        () =>
            container.read(downloadProvider).phase ==
            DownloadPhase.awaitingOverwrite,
      );
      await waitForText(tester, 'File already exists');

      // Overwrite + 应用到所有文件
      await tester.tap(find.text('Apply to all'));
      await tester.pump();
      await tester.tap(find.text('Overwrite'));
      await tester.pump();

      await settleTransfer(tester, container);
      expect(container.read(downloadProvider).phase, DownloadPhase.completed);
      expect(container.read(downloadProvider).completedCount, 2);
      expect(File('$appDocs/downloads/a.pdf').lengthSync(), 300);
      expect(File('$appDocs/downloads/b.pdf').lengthSync(), 300);
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('批量下载: 覆盖确认的 barrier dismiss（null）→ 批次中断、不开始传输', (
      tester,
    ) async {
      Directory('$appDocs/downloads').createSync(recursive: true);
      final existing = File('$appDocs/downloads/a.pdf')
        ..writeAsStringSync('old-content');

      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {
            '/home/user/a.pdf': Uint8List.fromList(
              List.generate(300, (i) => i % 256),
            ),
          },
        );
      final picker = FakeBatchDestinationPicker(
        result: FileDestination('$appDocs/downloads'),
      );
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('a.pdf')],
        appDocs: appDocs,
        picker: picker,
      );

      await tester.longPress(find.text('a.pdf'));
      await tester.pump();
      await tester.tap(find.byTooltip('Batch download'));
      await tester.pump();

      await waitUntil(
        tester,
        container,
        () =>
            container.read(downloadProvider).phase ==
            DownloadPhase.awaitingOverwrite,
      );

      // 点击 barrier（对话框外）= dismiss → 返回 null → 批次中断。
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(container.read(downloadProvider).phase, DownloadPhase.idle);
      // 传输未开始（既有文件未被修改）。
      expect(existing.readAsStringSync(), 'old-content');
      expect(sshClient.sftpClient.closeCalls, 0);
    });
  });
}
