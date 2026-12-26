import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr (backend flow / display)', () {
    testWidgets(
      'breadcrumb shows workspace label, tab segment, and pane segment '
      '(A9 display state / T11)',
      (tester) async {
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

        // 工作区标签 + tab 段 + pane 段（T11）。
        // tabId 保留快照解析出的真实值（w1:t1），因此即使是两段式 pane ID（w1:p1），
        // 也会显示 tab 段 "1"（真实标签）（L-1 / M-4）。
        expect(find.text('lab-ws1'), findsOneWidget);
        expect(find.text('1'), findsOneWidget); // tab 段（真实标签 '1'）
        expect(find.byIcon(Icons.tab), findsOneWidget);
        expect(find.text('Pane 1'), findsOneWidget);

        // T4：点击会话（workspace）段 → 打开通用底部弹窗的
        // workspace 列表（第 1 层）
        await tester.tap(find.text('lab-ws1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Session'), findsOneWidget);
      },
    );
    testWidgets(
      'T4: tab segment tap opens the selector at the tab stage (stage 2)',
      (tester) async {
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

        // 点击 tab 段（快照解析出的标签 '1'）→ 打开当前 workspace 的
        // tab 列表（第 2 层）
        await tester.tap(find.text('1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Window'), findsOneWidget);
        // 显示当前 workspace（lab-ws1）的标签页（index: name）
        expect(find.text('1: 1'), findsOneWidget);
      },
    );
    testWidgets(
      'T4: pane segment tap opens the selector at the pane stage (stage 3)',
      (tester) async {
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

        // 点击 pane 段（'Pane 1'）→ 打开当前 tab 的窗格列表（第 3 层）
        await tester.tap(find.text('Pane 1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Select Pane'), findsOneWidget);
        // A10：窗格显示名优先用 cwd（/tmp）
        expect(find.text('/tmp'), findsOneWidget);
      },
    );
    testWidgets(
      'M-4: tab segment shows the snapshot-resolved tab label (not a number)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrLabeledTabSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          settle: false,
        );

        // 旧实现（提取数字）会显示 '1'，而 M-4 显示真实标签 'editor'
        expect(find.text('editor'), findsOneWidget);
        expect(find.text('1'), findsNothing);
      },
    );
  });
}
