import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/widgets/key_overlay_widget.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

void main() {
  group('scrollSend P1: 合并发送、按键输入、方向反转（D6/H3/L0-a #4/#6）', () {
    testWidgets('TERM-SCROLL-021 合并发送：最多 8 个 tick 拼成 1 条命令，超出部分保留', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');
      client.sendKeysCommands.clear();

      // 拖拽累积 10 个 tick（timer 周期为 100ms）。
      await dragUpTicks(tester, 10);
      expect(client.sendKeysCommands, isEmpty, reason: 'flush 前不发送');

      // 第 1 次 flush：最多 8 个 tick 拼成 1 条命令，超出部分（2 个）保留。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~' * 8)),
        isTrue,
        reason: '8 个 tick 合并为 1 条命令（D6）',
      );
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~' * 9)),
        isFalse,
        reason: '单条命令最多 8 个 tick（超出部分不发送）',
      );

      // 第 2 次 flush：保留的 2 个 tick 被发送。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~' * 2)),
        isTrue,
        reason: '超出部分在下次 flush 时发送',
      );
    });

    testWidgets(
      'TERM-SCROLL-022 PgUp/PgDn 按键 → \x1b[5~ / \x1b[6~ 通过 sendScroll(key) 发送',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          settings: kKeySendSettings,
        );
        await enterMode(tester, 'Scroll Send Mode');
        client.sendKeysCommands.clear();

        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
        await tester.pump();
        expect(
          client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~')),
          isTrue,
          reason: '按 PgUp 发送 PgUp 序列（L2-2 #3 DoD）',
        );

        client.sendKeysCommands.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        expect(
          client.sendKeysCommands.any((c) => c.contains(r'\x1b[6~')),
          isTrue,
          reason: '按 PgDn 发送 PgDn 序列',
        );
      },
    );

    testWidgets('TERM-SCROLL-023 字符键走 sendText、无浮层、不入队', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');
      client.sendKeysCommands.clear();

      // 字符键 'a' → 通过 sendText（tmux send-keys -l）发送。
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, character: 'a');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(' -- a')),
        isTrue,
        reason: '字符键经 sendText 发送（(b) 全键发送）',
      );

      // 键浮层不显示（H3：不调用 _showKeyOverlay）。
      // 为与 SpecialKeysBar 常驻显示的 'PgUp' 按钮区分，
      // 只查找 KeyOverlayWidget 下的文本（隐藏时返回 shrink）。
      final overlay = find.byType(KeyOverlayWidget);
      expect(
        find.descendant(of: overlay, matching: find.text('PgUp')),
        findsNothing,
        reason: 'scrollSend 中键浮层不显示 PgUp（H3）',
      );
      expect(
        find.descendant(of: overlay, matching: find.text('a')),
        findsNothing,
      );

      // 未连接时不入队（立即丢弃、R6）。
      client.setConnected(SshConnectionState.disconnected);
      client.sendKeysCommands.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA, character: 'b');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pump();
      expect(client.sendKeysCommands, isEmpty, reason: '未连接时立即丢弃且不入队');
    });

    testWidgets('TERM-SCROLL-024 方向反转设置开启时拖拽方向反转（L0-a #4）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'none',
          fontSize: 10.0,
          scrollSendInput: 'key',
          invertScrollSendDirection: true,
        ),
      );
      await enterMode(tester, 'Scroll Send Mode');
      client.sendKeysCommands.clear();

      // 向上拖拽 → 反转后变为「向下滚动发送」（PgDn）。
      await dragUpTicks(tester, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[6~')),
        isTrue,
        reason: '反转开启：向上拖拽 = 向下滚动发送',
      );
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~')),
        isFalse,
      );
    });
  });
}
