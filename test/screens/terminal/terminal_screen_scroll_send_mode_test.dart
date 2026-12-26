import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/wheel_encoder.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

void main() {
  group('scrollSend P0: 模式状态机、单选、原子性（D9/C1）', () {
    testWidgets('TERM-SCROLL-016 normal → scrollSend → select 的 3 模式切换（互斥单选）', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      expect(mode(tester), TerminalMode.normal);

      // 设置菜单里并排 3 个 ListTile（不是 Switch）。
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expect(find.text('Normal Mode'), findsOneWidget);
      expect(find.text('Scroll Send Mode'), findsOneWidget);
      expect(find.text('Select / Copy Text'), findsOneWidget);
      expect(find.byType(Switch), findsNothing, reason: '二值 Switch 已废弃（D9）');

      // 选择 Scroll Send → 选中时只有 check 图标。
      await tester.tap(find.text('Scroll Send Mode'));
      await tester.pumpAndSettle();
      expect(mode(tester), TerminalMode.scrollSend);

      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expectSelectedMode(tester, 'Scroll Send Mode', true);
      expectSelectedMode(tester, 'Normal Mode', false);
      expectSelectedMode(tester, 'Select / Copy Text', false);
      await tester.tapAt(const Offset(20, 100)); // 关闭面板
      await tester.pumpAndSettle();

      // 选择 Select → Scroll Send 的选中被取消（互斥性）。
      await enterMode(tester, 'Select / Copy Text');
      expect(mode(tester), TerminalMode.select);
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      expectSelectedMode(tester, 'Select / Copy Text', true);
      expectSelectedMode(tester, 'Scroll Send Mode', false);
      await tester.tapAt(const Offset(20, 100));
      await tester.pumpAndSettle();

      // 切回 Normal。
      await enterMode(tester, 'Normal Mode');
      expect(mode(tester), TerminalMode.normal);
    });

    testWidgets('TERM-SCROLL-018 原子性契约: 进入 scrollSend 时 source==none、缓冲区为空', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );

      // 即使先在 select 下产生缓冲区再进入 scrollSend，
      // 原子性 setState（mode=scrollSend & source=none）+ 缓冲区清空（H5）
      // 依然成立。
      await enterMode(tester, 'Select / Copy Text');
      await enterMode(tester, 'Scroll Send Mode');

      final dynamic state = stateOf(tester);
      // source 为 none（C1）: copy-mode 自动检测在 scrollSend 期间也能触发。
      expect(state.scrollModeSourceForTesting(), ScrollModeSource.none);
      expect(mode(tester), TerminalMode.scrollSend);
      expect(state.hasBufferedUpdateForTesting(), isFalse);
      expect(state.bufferedContentForTesting(), '');
    });

    testWidgets('TERM-SCROLL-028 进入 scrollSend 时滚动到末尾（实时画面）', (tester) async {
      // 从回看历史的位置（顶端）进入 scrollSend 时会滚动到末尾。
      // scrollSend 期间本地滚动被禁用（D5），所以进入时
      // 显示实时画面的末尾。
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kFixedFontSettings,
        execOutputs: {
          // 超出视口（1920px）的 300 行内容。
          // 轮询会把对组合命令（capture-pane; cursor; pane_mode）的
          // 1 次响应拆成末尾 2 行，所以要让结尾是 cursor 行 + 空的 pane_mode 行
          // （pane_mode 为空 → 不触发 copy-mode 检测）。
          'capture-pane':
              '${List.generate(300, (i) => 'line-$i').join('\n')}\n'
              '1,299,80,300\n',
        },
      );

      ScrollPosition scrollPosition(WidgetTester tester) => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byType(AnsiTextView),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            ),
          )
          .position;

      final initial = scrollPosition(tester);
      expect(initial.maxScrollExtent, greaterThan(0), reason: '内容超出视口、处于可滚动状态');

      // 复现回看历史（顶端）的状态。
      initial.jumpTo(0);
      await tester.pump();
      expect(initial.pixels, 0);

      await enterMode(tester, 'Scroll Send Mode');
      expect(mode(tester), TerminalMode.scrollSend);

      // 模式切换会改变 physics、ScrollPosition 会被重建，所以重新获取。
      // scrollToBottom 的 animateTo(300ms) 已由 pumpAndSettle 消化。
      final after = scrollPosition(tester);
      expect(
        after.pixels,
        closeTo(after.maxScrollExtent, 1.0),
        reason: '进入 scrollSend 时要滚动到末尾',
      );
    });

    testWidgets('TERM-SCROLL-019 scrollSend: 无 SelectionArea + 拖动即发送 + 偏移不动', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');

      // 文本选择被禁用（仅 select 模式可用、D12）。
      expect(find.byType(SelectionArea), findsNothing);

      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 2);
      await tester.pump(const Duration(milliseconds: 100)); // flush
      await tester.pump();

      // 拖动 → 发送 PgUp（kind=key）（scrollSendInput='key'）。
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~')),
        isTrue,
        reason: '向上拖动时发送 PgUp',
      );
    });

    testWidgets('TERM-SCROLL-020 发送方式门控（D11）: wheel 有效时 SGR，回退到 key', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kFixedFontSettings, // scrollSendInput 默认为 'wheel'
      );
      await enterMode(tester, 'Scroll Send Mode');

      // 默认（'wheel' + tmux wheelSend=true）→ 发送 SGR 1006。
      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[<64;1;1M')),
        isTrue,
        reason: "设置 'wheel' + wheelSend 有效时发送 SGR",
      );

      // 用测试钩子强制 kind=key（已确认、沿用既有 *ForTesting 模式）。
      final dynamic state = stateOf(tester);
      state.overrideScrollSendKindForTesting(ScrollSendKind.key);
      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~')),
        isTrue,
        reason: '强制 kind=key 时回退到 PgUp（D11）',
      );
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[<64;1;1M')),
        isFalse,
      );

      // 传 null 恢复常规判定。
      state.overrideScrollSendKindForTesting(null);
      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands.any((c) => c.contains(r'\x1b[<64;1;1M')),
        isTrue,
        reason: '解除 override 后恢复常规判定（wheel）',
      );
    });
  });
}
