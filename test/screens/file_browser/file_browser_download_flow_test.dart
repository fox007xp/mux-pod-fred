import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_save_as_exporter.dart';
import 'helpers/download_flow_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String appDocs;

  /// 单个（tmp→Save-As）流程中使用的 getTemporaryDirectory 返回值。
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

  group('文件浏览器 单个下载链路（tmp→Save-As）', () {
    testWidgets('单个下载: 菜单 → 临时下载 → Save-As 确认 → completed', (tester) async {
      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {'/home/user/report.pdf': content},
        );
      final exporter = FakeSaveAsExporter(result: 'Download/report.pdf');
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('report.pdf')],
        appDocs: appDocs,
        appTmp: appTmp,
        exporter: exporter,
      );

      // 菜单 → Download（保存位置选择由 OS Save-As 负责，因此无对话框）。
      await tester.tap(find.text('report.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pump();
      await settleTransfer(tester, container);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.completedCount, 1);
      expect(state.failedCount, 0);
      // 用 Save-As 返回的路径更新 localPath。
      expect(state.items[0].localPath, 'Download/report.pdf');
      // export 以 tmp 实际路径（`_1` 编号）只调用 1 次。
      expect(exporter.calls, ['$appTmp/sftp_download/report_1.pdf']);
      // export 之后 tmp 文件被删除。
      expect(File('$appTmp/sftp_download/report_1.pdf').existsSync(), isFalse);
      // 不调用 SftpClient.close()（防止通道耗尽、closeCalls==0）
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('单个下载: Save-As 取消（null）→ cancelled + 删除 tmp', (tester) async {
      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = TestDownloadSftpClient(
          contentsByPath: {'/home/user/report.pdf': content},
        );
      final exporter = FakeSaveAsExporter(result: null); // Save-As 取消。
      final container = await pumpDownloadScreen(
        tester,
        sshClient: sshClient,
        entries: [downloadEntry('report.pdf')],
        appDocs: appDocs,
        appTmp: appTmp,
        exporter: exporter,
      );

      await tester.tap(find.text('report.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pump();
      await settleTransfer(tester, container);

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.cancelled);
      // tmp 残留文件被删除。
      expect(File('$appTmp/sftp_download/report_1.pdf').existsSync(), isFalse);
      expect(sshClient.sftpClient.closeCalls, 0);
    });
  });
}
