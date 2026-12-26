import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('T18: mutation 后树同步的单一化（H5/S4）', () {
    testWidgets('create tab（label + --focus）成功后经单一路径（force 重新获取）同步，'
        '并自动切换到新标签页的显示（Q-05、任务②）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // 连接时: w1:t1（w1:p1）/ create --focus 后的 force 重新获取: 旧 tab
        // 仍残留而新标签页 w1:t8（w1:p2）为 focused（S0 实测形状）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrNewTabActiveSnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.createHerdrTabForTesting(
        'w1',
        label: 'logs',
        focus: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any(
          (c) => c == "herdr tab create --workspace w1 --label 'logs' --focus",
        ),
        isTrue,
        reason:
            'tab 创建应通过 PaneWriter.createTab（herdr tab create --label --focus）执行',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'create tab 响应不含 layout，因此应通过 force 重新获取反映（T18）',
      );
      // 应用契约（创建后自动切换）: 即使旧 pane（w1:p1）仍残留在 snapshot 中，
      // 也通过 followBackendFocus 把显示切换到新标签页的 focused pane（w1:p2）。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('create tab sync -> w1:p2')),
        isTrue,
        reason: 'create 之后应执行 _syncAfterHerdrMutation（create tab sync）',
      );
      expect(
        events.any((e) => e.contains('switch target -> w1:p2')),
        isTrue,
        reason: '带 --focus 的 create 应把显示跟随到 snapshot 的 focused pane',
      );
      expect(find.text('Pane 2'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('空标签（null / 空字符串）以不带 --label + --focus 创建（Q-05、任务②）', (
      tester,
    ) async {
      final client = await pumpHerdrTerminal(
        tester,
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));

      // label: null → 不带 --label + --focus。
      var future = state.createHerdrTabForTesting('w1', focus: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      expect(
        client.execCommands.any(
          (c) => c == 'herdr tab create --workspace w1 --focus',
        ),
        isTrue,
        reason: 'label 为 null 时应不带 --label（默认名）并带 --focus 创建',
      );

      // label: 空字符串 → 同样不带 --label + --focus。
      future = state.createHerdrTabForTesting('w1', label: '', focus: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      expect(
        client.execCommands.any(
          (c) => c == 'herdr tab create --workspace w1 --focus',
        ),
        isTrue,
        reason: '空字符串标签也应不带 --label（默认名）并带 --focus 创建',
      );
      // 确认未发出含 --label 的 create（防止透传与规范化的回归）。
      expect(
        client.execCommands
            .where((c) => c.startsWith('herdr tab create'))
            .any((c) => c.contains('--label')),
        isFalse,
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('带标签的 create 依 focus 有无在 --focus 附加与显示跟随上分支'
        '（Q-05、任务②）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
            kHerdrSnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));

      // focus: true → 附加 --focus。
      var future = state.createHerdrTabForTesting(
        'w1',
        label: 'logs',
        focus: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      expect(
        client.execCommands.any(
          (c) => c == "herdr tab create --workspace w1 --label 'logs' --focus",
        ),
        isTrue,
        reason: 'focus: true 应附加 --focus',
      );

      // focus: null → 不带 --focus（焦点不变、herdr 默认）+ 不跟随显示。
      future = state.createHerdrTabForTesting('w1', label: 'logs');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      expect(
        client.execCommands.any(
          (c) => c == "herdr tab create --workspace w1 --label 'logs'",
        ),
        isTrue,
        reason: 'focus: null 不应附加 --focus',
      );
      // 同一 fixture（焦点 pane = 当前 pane）下两者都不切换
      // （保持 sticky、Codex 观点 ②）。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('switch target')),
        isFalse,
        reason: '不带 focus 的 create 应保持当前 tab（无切换提交）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('即使有 followBackendFocus，若 focused 信息缺失也保持当前显示'
        '（任务②、Codex 观点 ④）', (tester) async {
      await pumpHerdrTerminal(
        tester,
        // 连接时: w1:p1（焦点）/ force 重新获取: 全部 tab、pane 均非焦点
        // （focused 信息缺失）→ followBackendFocus 返回 null，回退到 sticky
        // 并保持当前显示（w1:p1）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotNoFocusInfoFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.syncAfterHerdrMutationForTesting(
        eventLabel: 'test mutation sync',
        policy: HerdrSyncTargetPolicy.followBackendFocus,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('switch target')),
        isFalse,
        reason: 'focused 信息缺失时应回退到 sticky 并保持当前显示',
      );
      expect(find.text('Pane 1'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('rename tab 成功后经单一路径（force 重新获取）同步（Q-05）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        execOutputQueues: {
          'herdr api snapshot': [kHerdrSnapshotFixture, kHerdrSnapshotFixture],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.renameHerdrTabForTesting('w1:t1', 'work');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any((c) => c == "herdr tab rename w1:t1 'work'"),
        isTrue,
        reason: 'tab rename 应通过 PaneWriter.renameTab（herdr tab rename）执行',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'rename tab 成功后也应走 _syncAfterHerdrMutation 单一路径',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('close tab 成功后经重新解析把目标迁到别的 pane（单一路径、连锁迁移）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // 连接时: 2 pane / close tab 后的 force 重新获取: 仅 w1:p2（w1:p1 消失）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrTwoPanesSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.closeHerdrTabForTesting('w1:t1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any((c) => c == 'herdr tab close w1:t1'),
        isTrue,
        reason: 'tab close 应通过 PaneWriter.closeTab（herdr tab close）执行',
      );
      // 单一路径: force 重新获取 → 重新解析后 w1:p1 消失 → 迁到 w1:p2。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('close tab sync -> w1:p2')),
        isTrue,
        reason: 'close tab 之后应执行 _syncAfterHerdrMutation（close tab sync）',
      );
      expect(
        events.any((e) => e.contains('switch target -> w1:p2')),
        isTrue,
        reason: '连锁 close 导致目标消失时，应经重新解析迁到别的 pane',
      );
      expect(find.text('Pane 2'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('close 成功后经重新解析把目标迁到别的 pane（单一路径、连锁迁移）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {'herdr pane read': 'hello\n'},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrTwoPanesSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
          ],
        },
        settle: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 打开 pane 选择器（点击 pane 段 'Pane 1'）。
      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Pane'), findsOneWidget);

      // w1:p1 的磁贴 ⋮ → Close Pane → 确认 → Close。
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Close Pane'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // 破坏性 close 是 `pane close` 的唯一路径。
      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane close w1:p1' || c == 'herdr pane close w1:p2',
        ),
        isTrue,
        reason: 'close 应通过 PaneWriter.closePane（herdr pane close）执行',
      );

      // 单一路径: force 重新获取 → 重新解析后 w1:p1 消失 → 迁到 w1:p2。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('close pane sync -> w1:p2')),
        isTrue,
        reason: 'close 之后应执行 _syncAfterHerdrMutation（close pane sync）',
      );
      expect(
        events.any((e) => e.contains('switch target -> w1:p2')),
        isTrue,
        reason: '破坏性操作导致目标消失时，应经重新解析迁到别的 pane',
      );

      // 消化 _scrollToCaret 的延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
