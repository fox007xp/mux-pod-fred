import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/tmux/pane_navigator.dart';
import 'package:flutter_muxpod/services/tmux/commands/layout.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('T18: mutation 后树同步的单一化（H5/S4）', () {
    testWidgets('syncAfterHerdrMutation 单一路径: force 重新获取后 target 发生变化时'
        '通过 _switchHerdrTarget 切换显示', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // 连接时: w1:p1 / 单一路径的 force 重新获取: 只有 w1:p2（w1:p1 消失）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.syncAfterHerdrMutationForTesting(
        eventLabel: 'test mutation sync',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      // 单一路径: force 重新获取（epoch++）→ 再解析 → 仅在 target 变化时切换。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('test mutation sync -> w1:p2')),
        isTrue,
        reason: '再解析确定为其他 pane 时应记录同步事件',
      );
      expect(
        events.any((e) => e.contains('switch target -> w1:p2')),
        isTrue,
        reason: 'target 变化时应调用 _switchHerdrTarget（切换提交）',
      );
      // 显示也更新为 w1:p2（面包屑 'Pane 2'）。
      expect(find.text('Pane 2'), findsOneWidget);
      // force 重新获取的实际 CLI（连接时 1 次 + 单一路径 1 次）。
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
      );

      // 消化 SnackBar 定时器 / 轮询后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('syncAfterHerdrMutation 单一路径: target 相同时不提交切换', (tester) async {
      await pumpHerdrTerminal(
        tester,
        // force 重新获取后 w1:p1 仍存在 → 继续显示（不切换）。
        execOutputQueues: {
          'herdr api snapshot': [kHerdrSnapshotFixture, kHerdrSnapshotFixture],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.syncAfterHerdrMutationForTesting(
        eventLabel: 'test mutation sync',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('switch target')),
        isFalse,
        reason: '对同一 pane 不应发出切换提交（防止闪烁）',
      );
      expect(find.text('Pane 1'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('split 成功后经单一路径（force 重新获取）反映，当前 pane 仍在则继续显示', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // split 响应不含 layout（T0 实测 6-a）→ 通过 force 重新获取反映。
        // split 后 snapshot 中仍有 w1:p1 → 继续显示（不切换）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrTwoPanesSnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.splitPaneForTesting(
        'w1:p1',
        SplitDirection.horizontal,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      // 经 PaneWriter 发出的 split 命令。
      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane split w1:p1 --direction right',
        ),
        isTrue,
        reason: 'split 应通过 PaneWriter.splitPane（herdr pane split）执行',
      );
      // 单一路径的 force 重新获取（连接时 1 次 + split 后 1 次）。
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'split 成功后应执行 _syncAfterHerdrMutation（force 重新获取）',
      );
      // 当前 pane（w1:p1）仍在 snapshot 中，因此不切换、继续显示。
      final events = herdrSwitchEvents(tester);
      expect(events.any((e) => e.contains('switch target')), isFalse);
      expect(find.text('Pane 1'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('focus 成功后经单一路径（force 重新获取）同步，显示切换到获得焦点的 pane', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // 连接时: w1:t1（w1:p1）/ focus 后的 force 重新获取: 旧 pane 仍存在，
        // 焦点移到 w1:p2（S0 实测形态）。滑动（方向焦点）属于
        // 伴随焦点移动的操作，因此要用 followBackendFocus 跟随。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrNewTabActiveSnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.focusHerdrPaneDirectionForTesting(
        SwipeDirection.right,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane focus --direction right --pane w1:p1',
        ),
        isTrue,
        reason: 'herdr 的方向焦点应通过 PaneWriter.focusPaneDirection 执行',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'focus 成功后也应走 _syncAfterHerdrMutation 单一路径',
      );
      // 滑动伴随焦点移动，因此即使旧 pane（w1:p1）仍在 snapshot 中，
      // 也要用 followBackendFocus 把显示切换到焦点所在 pane（w1:p2）。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('focus sync -> w1:p2')),
        isTrue,
        reason: 'focus 之后应执行 _syncAfterHerdrMutation（focus sync）',
      );
      expect(
        events.any((e) => e.contains('switch target -> w1:p2')),
        isTrue,
        reason: '方向焦点应把显示跟随到 snapshot 的 focused pane',
      );
      expect(find.text('Pane 2'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('rename pane 成功后经单一路径（force 重新获取）同步（Q-02）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        execOutputQueues: {
          'herdr api snapshot': [kHerdrSnapshotFixture, kHerdrSnapshotFixture],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.renameHerdrPaneForTesting('w1:p1', 'editor');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any((c) => c == "herdr pane rename w1:p1 'editor'"),
        isTrue,
        reason: 'pane rename 应通过 PaneWriter.renamePane（herdr pane rename）执行',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'rename pane 成功后也应走 _syncAfterHerdrMutation 单一路径',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
    testWidgets('zoom 成功后经单一路径（force 重新获取）同步（Q-02）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        execOutputQueues: {
          'herdr api snapshot': [kHerdrSnapshotFixture, kHerdrSnapshotFixture],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.zoomHerdrPaneForTesting('w1:p1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();

      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane zoom --pane w1:p1 --toggle',
        ),
        isTrue,
        reason: 'zoom 应通过 PaneWriter.zoomPane（herdr pane zoom --toggle）执行',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
        reason: 'zoom 成功后也应走 _syncAfterHerdrMutation 单一路径',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
