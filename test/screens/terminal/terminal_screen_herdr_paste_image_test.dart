import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/image_transfer_provider.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('T15: herdr paste / 图片传输 / copy-mode 替代（Q-06/H7）', () {
    testWidgets('Cmd 对话框的多行发送通过 send-text 粘贴（Q-06）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      // 从 SpecialKeysBar 的 Cmd 打开输入对话框并发送多行。
      await tester.tap(find.text('Cmd'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'echo hi');
      await tester.tap(find.text('Execute'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        client.execCommands.any(
          (c) => c.startsWith('herdr pane send-text w1:p1'),
        ),
        isTrue,
        reason: 'paste 应经 PaneWriter.pasteText → send-text 发送（Q-06）',
      );

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('图片传输（SFTP 上传 + 用 send-text 注入路径）', (tester) async {
      final image = FakeImageTransferNotifier()
        ..uploadResult = '/tmp/upload.png';
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
          'herdr pane read': 'hello\n',
        },
        imageTransferNotifier: image,
        settle: false,
      );

      // SpecialKeysBar 的图片按钮 → 关闭弹窗 → 手动推进状态。
      await tester.tap(find.byIcon(Icons.image_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(20, 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      image.emit(const ImageTransferState(phase: ImageTransferPhase.picking));
      await tester.pump();
      image.emit(
        ImageTransferState(
          phase: ImageTransferPhase.confirming,
          pickedImageBytes: base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
          ),
          pickedImageName: 'pixel.png',
          pendingRemotePath: '/tmp/pixel.png',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Upload Image'), findsOneWidget);
      await tester.tap(find.text('Upload'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // SFTP 上传（provider 侧）完成后，用 send-text 注入路径。
      expect(
        client.execCommands.any(
          (c) =>
              c.startsWith('herdr pane send-text w1:p1') &&
              c.contains('/tmp/upload.png'),
        ),
        isTrue,
        reason: '图片传输应通过 SFTP + send-text（发送路径）完成（Q-06）',
      );

      // 推进到 SnackBar（Uploaded）自动关闭，消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('Select 模式在 herdr 下不发出 copy-mode，仅用 pane read 历史', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
          'herdr pane read': 'history content\n',
        },
        settle: false,
      );

      // 设置菜单 → 'Select / Copy Text'（切换到选择模式）。
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Select / Copy Text'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // herdr 没有 copy-mode（H7）: 不会发出 tmux copy-mode 命令。
      expect(client.sendKeysCommands, isEmpty);
      // 历史通过 pane read（既有方式）获取。请求行数与用户设置
      // scrollbackLines（默认 10000、缺陷 4）保持一致。
      expect(
        client.execCommands.any(
          (c) =>
              c.startsWith('herdr pane read w1:p1') &&
              c.contains('--lines 10000'),
        ),
        isTrue,
        reason: 'Select 模式在 herdr 下仅基于 pane read 历史（H7）',
      );

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
