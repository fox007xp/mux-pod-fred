import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('Q-02: herdr pane 选择器的 Split（经分割预览）接线', () {
    testWidgets('点击分割预览里的活动 pane → Split Right 时发出 '
        'pane split 命令', (tester) async {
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

      // 点击分割预览内部（活动 pane、矩形 80x24 → 内联分割
      // 模式）→ Split Right 按钮。
      await tester.tap(
        find.byKey(const ValueKey('terminal-pane-layout-w1:p1')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('terminal-split-right-w1:p1')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane split w1:p1 --direction right',
        ),
        isTrue,
        reason: '分割预览必须发出 PaneWriter.splitPane（herdr pane split）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('分割预览里的 Split Down 发出 herdr pane split --direction down', (
      tester,
    ) async {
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

      await tester.tap(
        find.byKey(const ValueKey('terminal-pane-layout-w1:p1')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('terminal-split-down-w1:p1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane split w1:p1 --direction down',
        ),
        isTrue,
        reason: 'Split Down 必须发出 vertical 方向的 pane split',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
  group('N-T: herdr pane 选择器的分割预览（新增）', () {
    testWidgets('标题栏只有 Resize + 加载中固定 0.7（N-T1）', (tester) async {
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

      // 加载中: 不存在 Split / Rename / Zoom 的 tooltip。
      expect(find.byTooltip('Split Pane'), findsNothing);
      expect(find.byTooltip('Rename Pane'), findsNothing);
      expect(find.byTooltip('Zoom Pane'), findsNothing);
      // topExpected: true → 从加载中开始 maxHeight 固定为屏幕高度的 0.7
      // （与显示 top 之后的高度一致，不会跳变）。
      final sheetBox = tester.widget<ConstrainedBox>(
        find
            .ancestor(
              of: find.text('Select Pane'),
              matching: find.byType(ConstrainedBox),
            )
            .first,
      );
      final screenHeight = MediaQuery.sizeOf(
        tester.element(find.text('Select Pane')),
      ).height;
      expect(
        sheetBox.constraints.maxHeight,
        closeTo(screenHeight * 0.7, 0.001),
        reason: '由 topExpected 保证从加载中开始 maxHeight 固定 0.7',
      );

      await tester.pump(const Duration(milliseconds: 300));

      // 数据加载后: 标题栏只有 Resize。
      expect(find.byTooltip('Resize Pane'), findsOneWidget);
      expect(find.byTooltip('Split Pane'), findsNothing);
      expect(find.byTooltip('Rename Pane'), findsNothing);
      expect(find.byTooltip('Zoom Pane'), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('显示 herdr 可视化 + 活动 pane 是当前显示中的 pane（N-T2）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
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

      // 显示分割预览。
      expect(
        find.byKey(const ValueKey('terminal-pane-layout-w1:p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('terminal-pane-layout-w1:p2')),
        findsOneWidget,
      );

      // 活动 pane 的高亮以 _targetSource?.currentPaneId（= w1:p1、
      // 当前显示中的 pane）为准。非活动 pane 保持黑色半透明。
      Color? paneColorOf(String paneId) {
        final container = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byKey(ValueKey('terminal-pane-layout-$paneId')),
            matching: find.byType(AnimatedContainer),
          ),
        );
        return (container.decoration as BoxDecoration).color;
      }

      expect(paneColorOf('w1:p1'), isNot(Colors.black45));
      expect(paneColorOf('w1:p2'), Colors.black45);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('点击非活动 pane 切换到该 pane 并关闭面板（N-T3）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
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
      expect(find.text('Select Pane'), findsOneWidget);

      // 点击非活动 pane（w1:p2）→ 走选择（onPaneSelected）分支。
      await tester.tap(
        find.byKey(const ValueKey('terminal-pane-layout-w1:p2')),
      );
      await tester.pump();
      // 推进面板关闭动画 + 显示切换。
      await tester.pump(const Duration(milliseconds: 400));

      // 面板关闭，显示对象切换到 w1:p2。
      expect(find.text('Select Pane'), findsNothing);
      expect(find.text('Pane 2'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('带偏移的 rect（x:26 / y:1）下预览也以 0 起点完整显示（N-T4）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrResizedSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final paneFinder = find.byKey(
        const ValueKey('terminal-pane-layout-w1:p1'),
      );
      expect(paneFinder, findsOneWidget);

      // min 归一化: 减去 minLeft（26）/ minTop（1）后以 0 起点摆放。
      final positioned = tester.widget<Positioned>(
        find.ancestor(of: paneFinder, matching: find.byType(Positioned)).first,
      );
      expect(positioned.left, lessThan(1.0), reason: '减去 minLeft（26）后以 0 起点绘制');
      expect(positioned.top, lessThan(1.0), reason: '减去 minTop（1）后以 0 起点绘制');

      // 预览右端/下端都落在预览区域内（不被裁掉）。
      final stackRect = tester.getRect(
        find.ancestor(of: paneFinder, matching: find.byType(Stack)).first,
      );
      final paneRect = tester.getRect(paneFinder);
      expect(paneRect.right, lessThanOrEqualTo(stackRect.right + 0.5));
      expect(paneRect.bottom, lessThanOrEqualTo(stackRect.bottom + 0.5));

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
