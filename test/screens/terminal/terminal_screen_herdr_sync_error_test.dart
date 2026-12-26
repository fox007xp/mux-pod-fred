import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/herdr/herdr_commands.dart';
import 'package:flutter_muxpod/services/tmux/pane_navigator.dart';
import 'package:flutter_muxpod/services/tmux/commands/layout.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('T19: mutation 失败的分类通知（S4）', () {
    testWidgets('target-not-found（pane_not_found）以 SnackBar 通知 + 单一路径重新同步', (
      tester,
    ) async {
      final client = await pumpHerdrTerminal(
        tester,
        // split 因 pane_not_found 失败 → 重新同步（force 重新获取）后切到 w1:p2。
        execOutputs: {'herdr pane split': kPaneNotFoundErrorFixture},
        execExitCodes: {'herdr pane split': 1},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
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
      await tester.pump(const Duration(milliseconds: 100));

      // 分类通知（target-not-found）。
      expect(
        find.text('Target pane disappeared. Re-synced.'),
        findsOneWidget,
        reason: 'pane_not_found 应通知“Target pane disappeared. Re-synced.”',
      );
      // 后续处理: 单一路径强制重新获取 → 重新解析 → 切换到别的 pane。
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('split re-sync -> w1:p2')),
        isTrue,
        reason: 'target-not-found 之后应通过 _syncAfterHerdrMutation 重新同步',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
      );
      expect(find.text('Pane 2'), findsOneWidget);

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('close 的 pane_not_found 也以 SnackBar 通知 + 重新同步恢复', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr pane read': 'hello\n',
          'herdr pane close': kPaneNotFoundErrorFixture,
        },
        execExitCodes: {'herdr pane close': 1},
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

      await tester.tap(find.text('Pane 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Pane'), findsOneWidget);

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
      await tester.pump(const Duration(milliseconds: 100));

      // 目标已在其他设备上消失 → 分类通知 + 单一路径重新同步。
      expect(
        find.text('Target pane disappeared. Re-synced.'),
        findsOneWidget,
        reason: 'close 的 pane_not_found 也应按 target-not-found 分类通知',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('close re-sync -> w1:p2')),
        isTrue,
        reason: 'close 的 target-not-found 之后应通过 _syncAfterHerdrMutation 重新同步',
      );
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
      );

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('focus 的 no_neighbor 显示信息 SnackBar“No pane in that direction”'
        '且不做 force 重新获取（T19/T20 no_neighbor 补充）', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        // focus 返回无相邻（changed:false + reason:no_neighbor）。
        execOutputs: {'herdr pane focus': kFocusNoNeighborFixture},
      );

      // 发生前的 snapshot 获取次数（仅连接时 1 次）。
      final snapshotCountBefore = client.execCommands
          .where((c) => c.contains('herdr api snapshot'))
          .length;

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.focusHerdrPaneDirectionForTesting(
        SwipeDirection.right,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 分类通知（no_neighbor → 信息 SnackBar）。
      expect(
        find.text('No pane in that direction'),
        findsOneWidget,
        reason: 'focus 的 no_neighbor 应以信息 SnackBar 通知（S4/T19）',
      );
      // 无后续处理（T19 规格）: 不发出 force 重新获取与切换提交。
      final snapshotCountAfter = client.execCommands
          .where((c) => c.contains('herdr api snapshot'))
          .length;
      expect(
        snapshotCountAfter,
        snapshotCountBefore,
        reason:
            'no_neighbor 属于 soft 失败，因此不调用 _syncAfterHerdrMutation（force 重新获取）',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('switch target')),
        isFalse,
        reason: 'no_neighbor 仅做信息通知，不切换目标',
      );

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('rename pane 的 target-not-found 以 SnackBar 通知 + 单一路径重新同步（Q-02）', (
      tester,
    ) async {
      await pumpHerdrTerminal(
        tester,
        // rename 因 pane_not_found 失败 → 重新同步（force 重新获取）后切到 w1:p2。
        execOutputs: {'herdr pane rename': kPaneNotFoundErrorFixture},
        execExitCodes: {'herdr pane rename': 1},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.renameHerdrPaneForTesting('w1:p1', 'x');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 分类通知（target-not-found）+ 单一路径重新同步。
      expect(
        find.text('Target pane disappeared. Re-synced.'),
        findsOneWidget,
        reason: 'rename pane 的 pane_not_found 也应按 target-not-found 分类通知',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('rename pane re-sync -> w1:p2')),
        isTrue,
        reason:
            'rename pane 的 target-not-found 之后应通过 _syncAfterHerdrMutation 重新同步',
      );
      expect(find.text('Pane 2'), findsOneWidget);

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('zoom 的 pane_not_found 也以 SnackBar 通知 + 重新同步恢复（Q-02、迁移）', (
      tester,
    ) async {
      await pumpHerdrTerminal(
        tester,
        // zoom 因 pane_not_found 失败 → 重新同步（force 重新获取）后切到 w1:p2。
        execOutputs: {'herdr pane zoom': kPaneNotFoundErrorFixture},
        execExitCodes: {'herdr pane zoom': 1},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrSnapshotPane2Fixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.zoomHerdrPaneForTesting('w1:p1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 分类通知（target-not-found）+ 单一路径重新同步。
      expect(
        find.text('Target pane disappeared. Re-synced.'),
        findsOneWidget,
        reason: 'zoom 的 pane_not_found 也应按 target-not-found 分类通知',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('zoom re-sync -> w1:p2')),
        isTrue,
        reason: 'zoom 的 target-not-found 之后应通过 _syncAfterHerdrMutation 重新同步',
      );
      expect(find.text('Pane 2'), findsOneWidget);

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('close tab 的 target-not-found 也以 SnackBar 通知 + 重新同步恢复（Q-05）', (
      tester,
    ) async {
      await pumpHerdrTerminal(
        tester,
        execOutputs: {'herdr tab close': kPaneNotFoundErrorFixture},
        execExitCodes: {'herdr tab close': 1},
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
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Target pane disappeared. Re-synced.'),
        findsOneWidget,
        reason: 'close tab 的 tab_not_found 也应按 target-not-found 分类通知',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('close tab re-sync -> w1:p2')),
        isTrue,
        reason:
            'close tab 的 target-not-found 之后应通过 _syncAfterHerdrMutation 重新同步',
      );

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('server-down 仍按既有行为落到停止轮询 + 通知', (tester) async {
      final client = await pumpHerdrTerminal(
        tester,
        execExceptions: {'herdr pane split': HerdrServerNotRunningException()},
      );

      // server-down 发生前的轮询 read 次数。
      final readsBefore = client.execCommands
          .where((c) => c.contains('herdr pane read'))
          .length;

      final dynamic state = tester.state(find.byType(TerminalScreen));
      final future = state.splitPaneForTesting(
        'w1:p1',
        SplitDirection.horizontal,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 既有的 server-down 通知（带 Retry、停止轮询 + 缓存失效）。
      expect(
        find.textContaining('Herdr server is not responding'),
        findsOneWidget,
        reason: 'server-down 应落到既有的 _handleHerdrServerDown 通知',
      );

      // 停止轮询: 即使推进 2 秒也不再新发 pane read。
      final readsAfter = client.execCommands
          .where((c) => c.contains('herdr pane read'))
          .length;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        client.execCommands.where((c) => c.contains('herdr pane read')).length,
        readsAfter,
        reason: 'server-down 之后轮询应停止，不再重新发出 pane read',
      );
      expect(readsBefore, greaterThan(0));

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('重新同步后仍无目标时给出终态通知（不重连、R1）', (tester) async {
      await pumpHerdrTerminal(
        tester,
        // close 后（force 重新获取）workspace 消失（panes 为空）。
        execOutputs: {'herdr pane close': kPaneNotFoundErrorFixture},
        execExitCodes: {'herdr pane close': 1},
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrEmptySnapshotFixture,
          ],
        },
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      // 因没有直接执行 close 的测试钩子，直接调用单一路径的重新同步
      // （与 close 成功后的 _syncAfterHerdrMutation 同一路径）。
      final future = state.syncAfterHerdrMutationForTesting(
        eventLabel: 'close pane sync',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final result = await future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(result, isFalse, reason: '无法重新解析（全部 workspace 消失）时应为 false');
      expect(
        find.text('Herdr target pane not found'),
        findsOneWidget,
        reason: '应显示终态通知（不重连、R1）',
      );
      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('close pane sync: no target remains')),
        isTrue,
      );

      // 推进到 SnackBar 自动关闭（4s）以消化 pending timer。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });
  });
}
