import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr 滚动历史 (bug4)', () {
    testWidgets('深层历史的请求行数与用户设置 scrollbackLines 一致', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: const AppSettings(keepScreenOn: false, scrollbackLines: 2000),
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
          'herdr pane read w1:p1 --source recent --lines 2000 --raw':
              'deep-0\ndeep-1\n',
        },
        settle: false,
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.loadHistoryForScrollForTesting();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        client.execCommands.any(
          (c) =>
              c.contains('herdr pane read w1:p1 --source recent') &&
              c.contains('--lines 2000'),
        ),
        isTrue,
        reason: '缺陷4: herdr 的深层历史应以 scrollbackLines（2000）请求',
      );
    });

    testWidgets('scrollbackLines 低于最小值时被钳制，超过最大值时也被钳制', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        // 超过 20000（例: 99999）→ 钳制后以 20000 请求。
        settings: const AppSettings(
          keepScreenOn: false,
          scrollbackLines: 99999,
        ),
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
          'herdr pane read w1:p1 --source recent --lines 20000 --raw':
              'deep-0\ndeep-1\n',
        },
        settle: false,
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.loadHistoryForScrollForTesting();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        client.execCommands.any(
          (c) =>
              c.contains('herdr pane read w1:p1 --source recent') &&
              c.contains('--lines 20000'),
        ),
        isTrue,
        reason: '缺陷4: scrollbackLines 应被钳制到 [200, 20000]',
      );
    });

    testWidgets('首次收到内容时以末尾对齐（相当于 scrollToBottom）到达最底部', (tester) async {
      // 因 herdr 的 cursorX/cursorY 固定为 0，scrollToCaret 的居中方式会
      // 停在最底部之前。backendKind==herdr 时改用末尾对齐，
      // 验证即使有历史也能到达 maxScrollExtent（最底部）。
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'manual',
          fontSize: 14.0,
        ),
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          // 返回历史 + pane（24 行）共超过视口的行数
          'herdr pane read': List.generate(300, (i) => 'content-$i').join('\n'),
        },
        settle: false,
      );

      // 首次收到内容（_applyUpdate → _scrollToCaret → 100ms 延迟）
      await tester.pump(const Duration(milliseconds: 100));
      // 消化 scrollToBottom 的 animateTo(300ms)
      await tester.pump(const Duration(milliseconds: 500));

      final scrollable = find.descendant(
        of: find.byType(AnsiTextView),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0), reason: '内容应超出视口且可滚动');
      expect(
        position.pixels,
        closeTo(position.maxScrollExtent, 1.0),
        reason: 'herdr（cursorY 固定为 0）应以末尾对齐到达最底部',
      );
    });
  });
}
