import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_read.dart';
import 'package:flutter_muxpod/services/herdr/herdr_commands.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

class _ReResolvePropagationReader implements PaneContentReader {
  String pollContent = 'content from p1\n';
  bool failNextPoll = false;

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    if (failNextPoll) {
      failNextPoll = false;
      throw const HerdrTargetNotFoundException(
        kind: HerdrTargetNotFoundKind.pane,
        message: 'no such pane',
        errorCode: 'pane_not_found',
        exitCode: 1,
      );
    }
    return MultiplexerPaneSnapshot(content: pollContent);
  }
}

void main() {
  group('TerminalScreen herdr (backend flow / display)', () {
    testWidgets(
      'monitors server-down detection in the [HerdrSwitch] ring buffer (A8/T5b)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            // 结构化错误: server 未运行类 errorCode（A1 条件2）
            'herdr pane read':
                '{"error":{"code":"connection_refused","message":"connect refused"}}',
          },
          execExitCodes: {'herdr pane read': 1},
          settle: false,
        );
        // 触发轮询的 catch（首次轮询时 pane read 失败）
        await tester.pump(const Duration(milliseconds: 200));

        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('server-down detected')),
          isTrue,
          reason: 'server-down 检测应带 [HerdrSwitch] 记录到环形缓冲区',
        );
        expect(
          events.where((e) => e.startsWith('[HerdrSwitch]')).length,
          greaterThanOrEqualTo(1),
        );
      },
    );
    testWidgets(
      'monitors target-not-found detection in the [HerdrSwitch] ring buffer (A8/T5b)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            // 结构化错误: target 不存在（A2 再解析触发）
            'herdr pane read':
                '{"error":{"code":"pane_not_found","message":"no such pane"}}',
          },
          execExitCodes: {'herdr pane read': 1},
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 200));

        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('target-not-found detected')),
          isTrue,
          reason: 'target-not-found 检测应带 [HerdrSwitch] 记录到环形缓冲区',
        );
      },
    );
    testWidgets(
      'switch commit updates display state and polling target without mutation (A4/T6)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          initialPaneId: 'w1:p1',
          execOutputs: {'herdr pane read': 'content\n'},
          settle: false,
        );

        // 初始显示读取的是 w1:p1
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p1')),
          isTrue,
        );

        // 执行切换提交（生产中的调用方是选择器 T10。测试钩子
        // 直接调用 `_switchHerdrTarget` = 验证切换提交的唯一入口）
        final dynamic state = tester.state(find.byType(TerminalScreen));
        state.switchHerdrTargetForTesting('w1:p2');
        await tester.pump();

        // 显示对象切换事件会带 [HerdrSwitch] 记录到环形缓冲区（A8）
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('switch target -> w1:p2')),
          isTrue,
          reason: '显示对象切换应带 [HerdrSwitch] 记录到环形缓冲区',
        );

        // 清空内容 + boostPolling: 下一次轮询读取新 target
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p2')),
          isTrue,
          reason: '切换后新的 pane ID 应成为轮询对象',
        );

        // 仅切换: 不发出任何 mutation（select-pane 等 tmux/herdr CLI）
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
    testWidgets('switch to the same target is a no-op (L-3: no flicker)', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        initialPaneId: 'w1:p1',
        execOutputs: {'herdr pane read': 'content\n'},
        settle: false,
      );

      // 直接指定（initialPaneId）的初始显示: workspaceId 'w1' / tabId null。
      // 切换到同一 target（paneId / workspaceId / tabId 全部一致）时
      // 为 no-op，不做显示重置、切换事件与轮询加速。
      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.switchHerdrTargetForTesting('w1:p1');
      await tester.pump();

      final events = herdrSwitchEvents(tester);
      expect(
        events.any((e) => e.contains('switch target')),
        isFalse,
        reason: '切换到同一 target 应为 no-op 且不记录切换事件',
      );

      // 显示内容保持不变（no-op 不会清空内容）
      expect(find.textContaining('content'), findsWidgets);
    });
    testWidgets(
      'server-down stops polling, shows SnackBar with retry, no reconnect '
      '(A2/T7)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            // 结构化错误: server 未运行类 errorCode（A1 条件2）
            'herdr pane read':
                '{"error":{"code":"connection_refused","message":"connect refused"}}',
          },
          execExitCodes: {'herdr pane read': 1},
          settle: false,
        );

        // 首次轮询检测到 server-down 并停止轮询
        await tester.pump(const Duration(milliseconds: 200));

        // 监控（A8）: server-down 检测被记录到环形缓冲区
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('server-down')),
          isTrue,
          reason: 'server-down 检测应带 [HerdrSwitch] 记录到环形缓冲区',
        );

        // 显示 SnackBar + Retry（Retry = 重试）
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // 不重连（R1）: server-down 不进入重连循环，而是停止轮询
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        expect(notifier.reconnectCalls, 0, reason: 'server-down 时不应重连而应停止轮询');

        // 轮询停止: 之后 pane read 不再增加
        final readsAfterDown = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        await tester.pump(const Duration(milliseconds: 500));
        final readsLater = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        expect(
          readsLater,
          readsAfterDown,
          reason: 'server-down 之后轮询应停止且 pane read 不再增加',
        );

        // 推进到 SnackBar 自动关闭（4s），消化 pending timer
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 750));
      },
    );
    testWidgets(
      'target-not-found re-resolves via forced snapshot and switches pane '
      '(A2/T7)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            // 回退: 第 3 次及之后的 snapshot 返回重新获取的结果（w1:p2）
            'herdr api snapshot': kHerdrSnapshotPane2Fixture,
            'herdr pane read w1:p1':
                '{"error":{"code":"pane_not_found","message":"no such pane"}}',
            'herdr pane read w1:p2': 'hello from p2\n',
          },
          // 第 1 次（连接时解析）: w1:p1 / 第 2 次（强制重新获取）: w1:p2
          execOutputQueues: {
            'herdr api snapshot': [
              kHerdrSnapshotFixture,
              kHerdrSnapshotPane2Fixture,
            ],
          },
          execExitCodes: {'herdr pane read w1:p1': 1},
          settle: false,
        );

        // pane read w1:p1 得到 pane_not_found → 强制重新获取并再解析到 w1:p2
        await tester.pump(const Duration(milliseconds: 300));

        // 监控（A8）: 再解析成功被记录到环形缓冲区
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('re-resolve succeeded -> w1:p2')),
          isTrue,
          reason: '再解析成功应带 [HerdrSwitch] 记录到环形缓冲区',
        );

        // 显示对象切换到 w1:p2，下一次轮询读取新 target
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p2')),
          isTrue,
          reason: '再解析后新的 pane ID 应成为轮询对象',
        );
        expect(find.textContaining('hello from p2'), findsWidgets);

        // 不会发生重连（再解析不是重连，而是继续显示）
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        expect(
          notifier.reconnectCalls,
          0,
          reason: 'target-not-found 的再解析不应伴随重连',
        );
      },
    );
    testWidgets(
      're-resolve propagates the snapshot tabId/workspaceId into the display '
      'state (T3)',
      (tester) async {
        final reader = _ReResolvePropagationReader();

        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          initialPaneId: 'w1:p1',
          paneContentReader: reader,
          // 因为是直接指定（initialPaneId），首次 snapshot 获取只发生在再解析时
          execOutputs: {'herdr api snapshot': kHerdrSnapshotPane2Fixture},
          settle: false,
        );

        // 直接指定的初始显示中 tabId 未确定（2 段 pane ID），因此
        // 不显示 tab 段。
        expect(find.byIcon(Icons.tab), findsNothing);
        expect(find.textContaining('content from p1'), findsWidgets);

        // 让下一次轮询 read 以 target-not-found 失败 → 强制重新获取（w1:p2 的
        // snapshot）完成再解析，并把 tabId / workspaceId 传播给
        // _switchHerdrTarget。再解析后的轮询内容也一并替换。
        reader.failNextPoll = true;
        reader.pollContent = 'hello from p2\n';
        // 轮询失败 → 强制重新获取 → 再解析 → 切换提交
        await tester.pump(const Duration(milliseconds: 300));
        // 切换后的加速轮询读取新 target，内容被反映
        await tester.pump(const Duration(milliseconds: 300));

        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('re-resolve succeeded -> w1:p2')),
          isTrue,
          reason: '再解析成功应记录到环形缓冲区',
        );

        // 显示切换到 w1:p2，展示新 pane 的内容
        expect(
          find.textContaining('hello from p2'),
          findsWidgets,
          reason: '再解析后应显示新 pane 的内容',
        );

        // 再解析后的显示状态反映 snapshot 实际值（w1:p2 → tabId w1:t1），
        // 面包屑中显示 tab 段。
        expect(
          find.byIcon(Icons.tab),
          findsOneWidget,
          reason: '再解析确定的 tabId 应传播到显示状态并显示 tab 段',
        );
      },
    );
    testWidgets(
      'target-not-found terminal: re-resolve failure stops polling without '
      'reconnect (A2/T7)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            // 回退: 第 3 次及之后的 snapshot 也为空（对象不存在）
            'herdr api snapshot': kHerdrEmptySnapshotFixture,
            'herdr pane read':
                '{"error":{"code":"pane_not_found","message":"no such pane"}}',
          },
          // 第 1 次（连接时解析）: w1:p1 / 第 2 次（强制重新获取）: 无对象
          execOutputQueues: {
            'herdr api snapshot': [
              kHerdrSnapshotFixture,
              kHerdrEmptySnapshotFixture,
            ],
          },
          execExitCodes: {'herdr pane read': 1},
          settle: false,
        );

        await tester.pump(const Duration(milliseconds: 300));

        // 监控（A8）: 再解析失败被记录到环形缓冲区
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('re-resolve failed')),
          isTrue,
          reason: '再解析失败应带 [HerdrSwitch] 记录到环形缓冲区',
        );

        // 终态: 不重连（R1）
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        expect(notifier.reconnectCalls, 0, reason: '再解析失败的终态下不应重连');

        // SnackBar 通知（Retry = 重试）
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // 终态之后轮询停止，pane read 不再增加
        final readsAfterTerminal = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        await tester.pump(const Duration(milliseconds: 500));
        final readsLater = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        expect(
          readsLater,
          readsAfterTerminal,
          reason: '终态之后轮询应停止且 pane read 不再增加',
        );

        // 推进到 SnackBar 自动关闭（4s），消化 pending timer
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 750));
      },
    );
  });
}
