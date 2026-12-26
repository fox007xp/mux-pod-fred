import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('T14: herdr resize 两段式流程（选择弹窗 → 绝对值对话框、Q-04）', () {
    testWidgets('标题栏 Resize → 打开选择弹窗，只有 1 个 pane 时也始终显示（条件3）', (tester) async {
      await pumpHerdrAndOpenPaneSelector(tester);

      // 标题栏的 Resize → 显示选择弹窗。
      await tapHeaderResizeAndOpenChooser(tester);

      // 只有 1 个 pane 时也会打开选择弹窗（条件3、解决 C-1、不跳过）。
      expect(find.text('Resize Pane'), findsOneWidget);
      // 初始选择为当前显示的 pane（currentPaneId = w1:p1、cwd /tmp 标签）。
      expect(find.text('Selected: /tmp (80x24)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p1')),
        findsOneWidget,
      );

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('选择弹窗 → 对话框: 绝对值 Cols/Rows 输入、绝对值预设'
        '（旧 UI 元素已删除）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 绝对值 UI（与 tmux 同结构）: 概算预览、Cols/Rows 输入、预设。
      expect(find.text('Estimated'), findsOneWidget);
      expect(find.text('Cols'), findsOneWidget);
      expect(find.text('Rows'), findsOneWidget);
      expect(find.text('80x24 (Standard)'), findsOneWidget);
      expect(find.text('120x40 (Wide)'), findsOneWidget);
      // 旧 UI 元素已删除（用户决定）: Current 显示、方向键、相对量 chip。
      expect(find.text('Current: 80 x 24'), findsNothing);
      expect(find.byTooltip('Right'), findsNothing);
      expect(find.text('+20%'), findsNothing);
      expect(find.text('Direction'), findsNothing);
      expect(find.text('Amount'), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('绝对值输入: Cols 改变 +4 格 → 换算为相对量并发出 right 命令', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 把 Cols 改为 +4 格（100 → 104）并确认。
      await tapResizeDialogAndConfirm(tester, colsPlus: 4);

      // 相对换算: delta = 4 / 容器宽度(200) = 0.02 → 增长方向为 right（右邻）。
      expect(
        hasResizeCommand(
          client.execCommands,
          direction: 'right',
          paneId: 'w1:p1',
          expectedAmount: 4 / 200,
        ),
        isTrue,
        reason: '绝对值 Cols 的变化会换算为相对量（4/容器宽度）后发送',
      );
      // Rows 未变化（delta 0）→ 只发送 1 次。
      expect(
        client.execCommands.where((c) => c.startsWith('herdr pane resize')),
        hasLength(1),
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('缩小输入: Cols -4 格 → 对相邻 pane（w1:p2）的增长命令（方向反转）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 把 Cols 改为 -4 格（100 → 96）并确认。
      await tapResizeDialogAndConfirm(tester, colsMinus: 4);

      // 缩小会让相邻 pane 增长（用户决定5）:
      // 把目标 w1:p1 的缩小侧（right）= w1:p2，从 w1:p2 视角向目标侧（left）增长。
      expect(
        hasResizeCommand(
          client.execCommands,
          direction: 'left',
          paneId: 'w1:p2',
          expectedAmount: 4 / 200,
        ),
        isTrue,
        reason: '缩小通过对相邻 pane 的增长实现（--pane 变为 w1:p2）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('预设 80x24 → 通过相邻增长发送 Cols 缩小（Rows 无纵向相邻故不发送）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 绝对值预设 80x24 → Cols 100→80（-20）、Rows 70→24（-46）。
      await tapResizeDialogAndConfirm(tester, presetLabel: '80x24 (Standard)');

      // Cols: delta = -20/容器宽度(200) = -0.1 → 缩小 → 让相邻 w1:p2 以 left 增长。
      expect(
        hasResizeCommand(
          client.execCommands,
          direction: 'left',
          paneId: 'w1:p2',
          expectedAmount: 20 / 200,
        ),
        isTrue,
      );
      // Rows: 虽为缩小但纵向无相邻 → 不发送（命令只有 1 次）。
      expect(
        client.execCommands.where((c) => c.startsWith('herdr pane resize')),
        hasLength(1),
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('2 pane: 在选择弹窗中选 w1:p2 → 显示警告、--pane w1:p2、增长方向 left', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);

      // 初始选择为当前显示的 pane（w1:p1、cwd /a 标签、条件10）。
      expect(find.text('Selected: /a (100x70)'), findsOneWidget);

      // 在选择弹窗中选 w1:p2 → 执行前再校验（条件11）匹配成功。
      await tester.tap(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p2')),
      );
      await tester.pump();
      expect(find.text('Selected: /b (100x70)'), findsOneWidget);
      await tapChooserResize(tester);

      // pane 2 个以上 → 显示警告（条件4、与 tmux 同级别）。
      expect(find.text('Other pane sizes may also change.'), findsOneWidget);

      // Cols +4 → w1:p2 只有左邻（w1:p1）→ 增长方向为 left。
      await tapResizeDialogAndConfirm(tester, colsPlus: 4);

      expect(
        hasResizeCommand(
          client.execCommands,
          direction: 'left',
          paneId: 'w1:p2',
          expectedAmount: 4 / 200,
        ),
        isTrue,
        reason: '在选择弹窗中选的 pane（w1:p2）反映到 --pane，方向为左邻',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('磁贴 ⋮ Resize 也经选择弹窗、初始选择为当前显示的 pane（条件10）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 磁贴 w1:p2 的 ⋮ → Resize Pane（磁贴 ⋮ 入口）。
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('mux-sel-pane-w1:p2')),
          matching: find.byIcon(Icons.more_vert),
        ),
      );
      // 消化 PopupMenu 的显示动画。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Resize Pane'));
      // `_closeSelectorThen` 的 200ms 延迟之后打开选择弹窗。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));

      // 初始选择不是被点击的磁贴（w1:p2），而是当前显示的 pane（w1:p1）
      // （用户决定①、条件10）。
      expect(find.text('Selected: /a (100x70)'), findsOneWidget);
      expect(find.text('Selected: /b (100x70)'), findsNothing);

      // 直接确认 → 当前显示的 pane 成为操作对象（Cols +4 → right 增长）。
      await tapChooserResize(tester);
      await tapResizeDialogAndConfirm(tester, colsPlus: 4);

      expect(
        hasResizeCommand(
          client.execCommands,
          direction: 'right',
          paneId: 'w1:p1',
          expectedAmount: 4 / 200,
        ),
        isTrue,
        reason: '磁贴 ⋮ 入口也经选择弹窗，初始选择统一为 currentPaneId',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('changed:false（分割边界之外）时显示提示性 SnackBar', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
          // resize 在分割边界之外返回 changed:false。
          'herdr pane resize': kHerdrResizeUnchangedFixture,
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);
      await tapResizeDialogAndConfirm(tester, colsPlus: 4);

      expect(
        find.text('No change at the split boundary'),
        findsOneWidget,
        reason: 'changed:false 应作为 soft 失败给出提示',
      );

      // 推进到 SnackBar 自动关闭（4s），消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('单个 pane 时没有相邻 pane，不发送 resize 命令', (tester) async {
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

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 即使把 Cols 改变 +4 格，因没有相邻 pane 导致方向解析失败 → 不发送。
      await tapResizeDialogAndConfirm(tester, colsPlus: 4);

      expect(
        client.execCommands.where((c) => c.startsWith('herdr pane resize')),
        isEmpty,
        reason: '没有相邻 pane 时方向解析失败且不发送',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('3 pane: 预设 120x40 → Cols/Rows 都变化 → 按 Cols→Rows 顺序发送 2 次', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrThreePaneLayoutSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapHeaderResizeAndOpenChooser(tester);
      await tapChooserResize(tester);

      // 预设 120x40 → Cols 100→120（+20）、Rows 35→40（+5）。
      // w1:p1 同时有右邻（p2）与下邻（p3）。
      await tapResizeDialogAndConfirm(tester, presetLabel: '120x40 (Wide)');

      final resizeCmds = client.execCommands
          .where((c) => c.startsWith('herdr pane resize'))
          .toList();
      expect(resizeCmds, hasLength(2), reason: 'Cols 与 Rows 都变化时发送 2 次');
      // 顺序为 Cols → Rows（用户决定6）。
      expect(resizeCmds[0], contains('--direction right'));
      expect(resizeCmds[0], contains('--pane w1:p1'));
      expect(amountOf(resizeCmds[0])!, closeTo(20 / 200, 1e-9));
      expect(resizeCmds[1], contains('--direction down'));
      expect(resizeCmds[1], contains('--pane w1:p1'));
      expect(amountOf(resizeCmds[1])!, closeTo(5 / 70, 1e-9));

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
