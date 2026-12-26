import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('Q-05: herdr tab 选择器的 tab CRUD 接线', () {
    testWidgets('点击标题栏的 New Tab 按钮打开标签输入对话框，留空 Create 时 '
        '发出 tab create --focus，并自动切换到新标签页的显示', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {'herdr pane read': 'hello\n'},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotWithLayoutFixture, // 连接时: w1:t1（单个 pane）
            kHerdrNewTabActiveSnapshotFixture, // create --focus 之后: 新标签页 focused
          ],
        },
        settle: false,
      );

      await tester.tap(find.text('1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Window'), findsOneWidget);

      expect(find.byTooltip('New Tab'), findsOneWidget);
      await tester.tap(find.byTooltip('New Tab'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));

      // 标签输入对话框（允许留空、确认按钮 'Create'）。
      expect(find.text('New Tab'), findsOneWidget);
      await tester.tap(find.text('Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // 留空确认 = 默认名（不带 --label）+ --focus（沿用原有的立即创建 +
      // 焦点移动、L-3）。
      expect(
        client.execCommands.any(
          (c) => c == 'herdr tab create --workspace w1 --focus',
        ),
        isTrue,
        reason: 'New Tab 留空确认时应发出不带 --label + --focus 的 tab create',
      );
      // 应用契约（创建后自动切换）: 即使旧 pane（w1:p1）仍存在，也显示新标签页的
      // focused pane（w1:p2）。
      expect(
        find.text('Pane 2'),
        findsOneWidget,
        reason: 'New Tab 创建后显示应自动切换到新标签页',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('New Tab 中只输入空白时按默认创建（不带 --label + --focus）', (tester) async {
      final client = await pumpHerdrAndOpenTabSelector(tester);

      await tester.tap(find.byTooltip('New Tab'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        client.execCommands.any(
          (c) => c == 'herdr tab create --workspace w1 --focus',
        ),
        isTrue,
        reason: '仅空白的标签经 trim 归一化后为 null，因此创建时不带 --label',
      );
      expect(
        client.execCommands
            .where((c) => c.startsWith('herdr tab create'))
            .any((c) => c.contains('--label')),
        isFalse,
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('New Tab 中输入标签时以 --label \'<label>\' --focus 创建', (
      tester,
    ) async {
      final client = await pumpHerdrAndOpenTabSelector(tester);

      await tester.tap(find.byTooltip('New Tab'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('New Tab'), findsOneWidget);

      // 实际输入标签（trim 后仍非 null 的路径）。
      await tester.enterText(find.byType(TextField), 'logs');
      await tester.tap(find.text('Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        client.execCommands.any(
          (c) => c == "herdr tab create --workspace w1 --label 'logs' --focus",
        ),
        isTrue,
        reason: '有标签输入时 trim 后仍非 null，因此应发出 --label \'<label>\' + --focus',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('取消 New Tab 对话框时不发出命令', (tester) async {
      final client = await pumpHerdrAndOpenTabSelector(tester);

      await tester.tap(find.byTooltip('New Tab'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('New Tab'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        client.execCommands.where((c) => c.startsWith('herdr tab create')),
        isEmpty,
        reason: '取消时应因 mounted 守卫而不发出命令',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('磁贴 ⋮ → Rename Window 时发出 tab rename 命令', (tester) async {
      final client = await pumpHerdrAndOpenTabSelector(tester);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Rename Window'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // 输入对话框（初始值 = 当前标签 '1'）→ 修改后确认。
      expect(find.text('Rename Tab'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'work');
      await tester.tap(find.text('Rename'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        client.execCommands.any((c) => c == "herdr tab rename w1:t1 'work'"),
        isTrue,
        reason: 'Rename Tab UI 应发出 PaneWriter.renameTab（herdr tab rename）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('磁贴 ⋮ → Close Window 时在确认连锁 close 后发出 tab close', (
      tester,
    ) async {
      final client = await pumpHerdrAndOpenTabSelector(tester);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Close Window'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // 最后一个 tab（单 tab fixture）→ 确认 workspace 连锁结束的文案。
      expect(find.text('Close Tab?'), findsOneWidget);
      expect(
        find.textContaining('last tab in this workspace'),
        findsOneWidget,
        reason: '关闭最后一个 tab 时应确认 workspace 连锁 close（R2）',
      );

      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        client.execCommands.any((c) => c == 'herdr tab close w1:t1'),
        isTrue,
        reason: 'Close Tab UI 应发出 PaneWriter.closeTab（herdr tab close）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
