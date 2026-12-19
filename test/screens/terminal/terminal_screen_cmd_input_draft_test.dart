import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/terminal_test_scaffold.dart';

/// Cmd 输入框（TERM-INPUT-008）的文本框。
Finder get _field => find.byType(TextField);

const _needsConnectionText =
    'Multi-line send requires a live connection; please retry.';
const _sendFailedText = 'Send failed, please retry';

/// Cmd 输入框（TERM-INPUT-008）发送失败时保留草稿的 widget 测试。
void main() {
  String fieldText(WidgetTester tester) =>
      tester.widget<TextField>(_field).controller!.text;

  Future<void> openCmd(WidgetTester tester) async {
    await tester.tap(find.text('Cmd'));
    await tester.pumpAndSettle();
  }

  Future<void> closeCmd(WidgetTester tester) async {
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  }

  /// 消化 SnackBar 的自动关闭定时器。
  Future<void> drainSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  group('Cmd input dialog keeps the draft when the send fails', () {
    testWidgets(
      'disconnected multi-line send closes the dialog, keeps the draft and '
      'shows a visible prompt',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(tester);
        await openCmd(tester);
        await tester.enterText(_field, 'echo one\necho two');

        // 只改 state、不向 stream 推事件，避免拉起重连流程。
        client.state = SshConnectionState.disconnected;

        await tester.tap(find.text('Execute'));
        await tester.pumpAndSettle();

        // 未连接多行时沿用既有提示；面板关闭后它没有被遮挡。
        final prompt = find.text(_needsConnectionText);
        expect(prompt, findsOneWidget);
        expect(prompt.hitTestable(), findsOneWidget);
        expect(
          client.execCommands.any((c) => c.contains('paste-buffer')),
          isFalse,
        );
        // 面板关闭。
        expect(_field, findsNothing);

        // 重新打开，草稿还在。
        await drainSnackBar(tester);
        await openCmd(tester);
        expect(fieldText(tester), 'echo one\necho two');
        await closeCmd(tester);
      },
    );

    testWidgets('connected send closes the dialog and clears the draft', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(tester);
      await openCmd(tester);
      await tester.enterText(_field, 'echo hi');

      await tester.tap(find.text('Execute'));
      await tester.pumpAndSettle();

      expect(
        client.execCommands.any((c) => c.contains('paste-buffer')),
        isTrue,
      );
      expect(_field, findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      // 再次打开时草稿已清空。
      await openCmd(tester);
      expect(fieldText(tester), isEmpty);
      await closeCmd(tester);
    });

    testWidgets(
      'paste failure closes the dialog, keeps the draft and shows a visible '
      'prompt',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          execExceptions: {'load-buffer': Exception('boom')},
        );
        await openCmd(tester);
        await tester.enterText(_field, 'echo hi');

        await tester.tap(find.text('Execute'));
        await tester.pumpAndSettle();

        final prompt = find.text(_sendFailedText);
        expect(prompt, findsOneWidget);
        expect(prompt.hitTestable(), findsOneWidget);
        // 粘贴命令发出过，并在 SSH 执行时失败。
        expect(
          client.execCommands.any((c) => c.contains('load-buffer')),
          isTrue,
        );
        // 面板关闭。
        expect(_field, findsNothing);

        // 重新打开，草稿还在。
        await drainSnackBar(tester);
        await openCmd(tester);
        expect(fieldText(tester), 'echo hi');
        await closeCmd(tester);
      },
    );

    testWidgets(
      'disconnected single-line send is queued and closes the dialog',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(tester);
        await openCmd(tester);
        await tester.enterText(_field, 'echo hi');

        // 只改 state、不向 stream 推事件，避免拉起重连流程。
        client.state = SshConnectionState.disconnected;

        await tester.tap(find.text('Execute'));
        await tester.pumpAndSettle();

        expect(find.text(_needsConnectionText), findsNothing);
        expect(find.text(_sendFailedText), findsNothing);
        expect(
          client.execCommands.any((c) => c.contains('paste-buffer')),
          isFalse,
        );
        // 已入队视为已处理：输入框关闭。
        expect(_field, findsNothing);
      },
    );

    testWidgets('empty text closes the dialog without a prompt', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(tester);
      await openCmd(tester);
      await tester.enterText(_field, '');

      // 空文本没有内容可发送，不算失败：直接关闭面板。
      await tester.tap(find.text('Execute'));
      await tester.pumpAndSettle();

      expect(_field, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(
        client.execCommands.any((c) => c.contains('paste-buffer')),
        isFalse,
      );
    });
  });
}
