import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/widgets/multiplexer_tiles.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr (backend flow / display)', () {
    testWidgets(
      'T10 selectors (workspace → tab → pane) each close on selection and '
      'switch the displayed pane via the single commit without mutation',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrTwoWorkspaceSnapshotFixture,
            'herdr pane read w1:p1': 'content from p1\n',
            'herdr pane read w2:p1': 'content from p2\n',
          },
          settle: false,
        );

        // 初始显示解析为 w1:p1（来自快照）
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p1')),
          isTrue,
        );

        // workspace 选择器（对应 Select Session）：点击会话栏段
        await tester.tap(find.text('lab-ws1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Session'), findsOneWidget);
        expect(find.text('lab-ws2'), findsOneWidget);

        // 选中 workspace → 立即关闭底部弹层并提交切换（切到该 workspace 的焦点窗格）
        await tester.tap(find.byKey(const ValueKey('mux-sel-session-lab-ws2')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Session'), findsNothing);
        expect(find.text('Select Window'), findsNothing);

        // A8 监控：切换事件已写入环形日志缓冲区
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('switch target -> w2:p1')),
          isTrue,
          reason: '选择 workspace 会触发切换提交（_switchHerdrTarget）',
        );

        // 轮询读取新目标的内容
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w2:p1')),
          isTrue,
          reason: '切换后新 pane ID 成为轮询目标',
        );
        expect(find.textContaining('content from p2'), findsWidgets);
        // T11：顶部面包屑中的 workspace 标签更新为所选结果
        expect(
          find.text('lab-ws2'),
          findsOneWidget,
          reason: '面包屑上的 workspace 名称更新为所选条目的标签',
        );

        // tab 选择器（对应 Select Window）：展示当前 workspace（lab-ws2）的 tab 列表
        await tester.tap(find.text('1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Window'), findsOneWidget);
        expect(find.text('1: 1'), findsOneWidget);

        // 选中 tab → 立即关闭弹层（因目标与当前相同，不产生切换操作）
        await tester.tap(find.byKey(const ValueKey('mux-sel-window-w2:t1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Window'), findsNothing);
        expect(find.text('Select Pane'), findsNothing);

        // 窗格选择器（对应 Select Pane）：展示当前 tab 的窗格列表。
        // A10：窗格显示名优先取 currentPath（cwd=/var）
        await tester.tap(find.text('Pane 1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Pane'), findsOneWidget);
        expect(find.text('/var'), findsOneWidget);

        // 选中窗格 → 立即关闭弹层并提交切换
        await tester.tap(find.byKey(const ValueKey('mux-sel-pane-w2:p1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Pane'), findsNothing);

        // 通过选择器切换时不会发出任何写操作命令
        expect(
          client.execCommands.any((c) => c.contains('select-pane')),
          isFalse,
        );
        expect(
          client.execCommands.any((c) => c.contains('herdr pane focus')),
          isFalse,
        );
      },
    );
    testWidgets('T10 selectors highlight the current display target as initial '
        'emphasis (workspace/tab/pane)', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        settle: false,
      );

      // workspace 选择器（对应 Select Session）：当前目标（w1:p1）
      // 其所属 workspace 显示为选中态（ActiveListTile 在选中态下标题
      // 加粗）
      await tester.tap(find.text('lab-ws1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Session'), findsOneWidget);
      final wsTitle = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('mux-sel-session-lab-ws1')),
          matching: find.text('lab-ws1'),
        ),
      );
      expect(wsTitle.style?.fontWeight, FontWeight.bold);

      // 关闭弹层后打开 tab 选择器：当前 tab（w1:t1）显示为选中态
      await tester.tapAt(const Offset(500, 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Session'), findsNothing);

      await tester.tap(find.text('1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Window'), findsOneWidget);
      final tabTitle = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('mux-sel-window-w1:t1')),
          matching: find.text('1: 1'),
        ),
      );
      expect(tabTitle.style?.fontWeight, FontWeight.bold);

      // 关闭弹层后打开窗格选择器：当前窗格（w1:p1，cwd=/tmp）显示为
      // 选中态，窗格显示名优先取 cwd（A10）
      await tester.tapAt(const Offset(500, 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Window'), findsNothing);

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Pane'), findsOneWidget);
      expect(find.text('/tmp'), findsOneWidget);
      final paneTitle = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('mux-sel-pane-w1:p1')),
          matching: find.text('/tmp'),
        ),
      );
      expect(paneTitle.style?.fontWeight, FontWeight.bold);

      // 关闭选择器弹层
      await tester.tapAt(const Offset(500, 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Pane'), findsNothing);
    });
    testWidgets(
      'H-1 same-label workspaces (tmp w3/w4 pattern) highlight only the '
      'sessionId-matched workspace in the session selector',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'tmp',
          sessionId: 'w2',
          execOutputs: {
            'herdr api snapshot': kHerdrSameLabelSnapshotFixture,
            'herdr pane read': 'content from w2\n',
          },
          settle: false,
        );

        // 当前目标解析为 sessionId=w2 的 workspace（w2:p1）。
        // 打开 workspace 选择器（对应 Select Session）。
        await tester.tap(find.text('tmp'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Session'), findsOneWidget);

        // 列表中会显示两个同名标签 "tmp" 的 workspace（分属 w1 / w2）。
        final tiles = tester
            .widgetList<MultiplexerSessionTile>(
              find.byType(MultiplexerSessionTile),
            )
            .toList();
        expect(tiles, hasLength(2));
        expect(tiles.map((t) => t.session.name).toSet(), {'tmp'});

        // 高亮判断严格以唯一 ID 为准：
        // 只有 sessionId 匹配（w2）的 workspace 变为激活态，
        // 即使标签同名，ID 不匹配（w1）也不会高亮。
        final activeById = {for (final t in tiles) t.session.id: t.isActive};
        expect(activeById['w2'], isTrue, reason: '只有当前 workspace ID（w2）被高亮');
        expect(
          activeById['w1'],
          isFalse,
          reason: '即便同名 "tmp"，ID 不一致（w1）也不会被高亮',
        );
      },
    );
    testWidgets('M2 回归：tmux 下正常显示窗格指示器', (tester) async {
      // tmux 后端：kFullTreeOutput 里的 mysession/shell 窗口
      // 包含 %0/%1 两个窗格，因此会渲染窗格指示器。
      await TerminalTestScaffold.pumpTerminalScreen(tester);
      expect(paneIndicatorPainter(), findsWidgets);
    });
  });
  group('TerminalScreen herdr 选择器防重复点击守卫 (bug3)', () {
    testWidgets('弹层打开期间再次点击会被忽略，不会重复弹出多个弹层', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoWorkspaceSnapshotFixture,
          'herdr pane read w1:p1': 'content from p1\n',
          'herdr pane read w2:p1': 'content from p2\n',
        },
        settle: false,
      );

      // 连续点击 workspace 栏段（lab-ws1）。
      // 第一次点击后 _herdrSelectorOpening 变为 true，之后的点击
      // 会被守卫忽略（弹层不会重复打开 · bug3）。
      await tester.tap(find.text('lab-ws1'));
      await tester.tap(find.text('lab-ws1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 页面上只显示一个弹层（未重复打开 · bug3）。
      expect(find.text('Select Session'), findsOneWidget);

      // 关闭弹层后标志位重置，可以再次正常打开。
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('lab-ws1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Select Session'),
        findsOneWidget,
        reason: '关闭弹层后能够再次打开选择器',
      );
    });
  });
}
