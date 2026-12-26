import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr (backend flow / display)', () {
    testWidgets(
      'herdr reconnect re-resolves the target from a fresh snapshot and keeps '
      'polling without tmux tree refresh (T9a)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            // 回退: 第 3 次及以后的 snapshot 也返回已重新获取的（w1:p2）
            'herdr api snapshot': kHerdrSnapshotPane2Fixture,
            'herdr pane read w1:p1': 'content from p1\n',
            'herdr pane read w1:p2': 'content from p2\n',
          },
          // 第 1 次（连接时解析）: w1:p1 / 第 2 次（重连后重新解析）: w1:p2
          execOutputQueues: {
            'herdr api snapshot': [
              kHerdrSnapshotFixture,
              kHerdrSnapshotPane2Fixture,
            ],
          },
          settle: false,
        );

        // 首次显示: 正在 read w1:p1
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p1')),
          isTrue,
        );

        // 重连成功（经由 SshNotifier 的回调）
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        notifier.onReconnectSuccess?.call();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        // 因 _applyUpdate 可能被延后到 post-frame，先确定绘制
        await tester.pump();

        // 重连后: 经由新 adapter 的 cache（`identical` 替换检测）重新获取 snapshot，
        // 并把目标重新解析为 w1:p2（epoch++ 在 cache 内部）
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('re-resolve after reconnect -> w1:p2')),
          isTrue,
          reason: '重连后的目标重新解析应记录到环形缓冲区',
        );

        // 显示切换到 w1:p2，轮询读取新目标
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p2')),
          isTrue,
          reason: '重连后的轮询应读取重新解析出的新 pane ID',
        );
        expect(find.textContaining('content from p2'), findsWidgets);

        // tmux 树更新在 herdr 下不触发（既有缺陷修复、A7）
        expect(
          client.execCommands.any((c) => c.contains('list-panes -a')),
          isFalse,
          reason: 'herdr 下不应启动 _startTreeRefresh（list-panes）',
        );

        // 消化重连后首次应用内容时调度的 _scrollToCaret 的
        // 100ms 延迟定时器（轮询定时器由 dispose 销毁）
        await tester.pump(const Duration(milliseconds: 200));
      },
    );
    testWidgets(
      'herdr reconnect to the same pane keeps the display without a switch '
      '(T9a)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read w1:p1': 'content from p1\n',
          },
          settle: false,
        );

        expect(find.textContaining('content from p1'), findsWidgets);

        // 重连成功（重新解析到同一 snapshot → 无切换提交）
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        notifier.onReconnectSuccess?.call();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('re-resolve after reconnect -> w1:p1')),
          isTrue,
          reason: '应记录重连后的重新解析（同一 pane）',
        );
        expect(
          events.any((e) => e.contains('switch target')),
          isFalse,
          reason: '重新解析到同一 pane 时不应发生切换提交',
        );

        // 显示继续，轮询也持续读取同一 pane
        expect(find.textContaining('content from p1'), findsWidgets);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          client.execCommands.any((c) => c.contains('herdr pane read w1:p1')),
          isTrue,
          reason: '重连后同一 pane 的轮询应继续',
        );
      },
    );
    testWidgets(
      'herdr lifecycle: resume restarts polling after server-down suspension '
      'without tmux tree refresh (T9b)',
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

        // 首次轮询检测到 server-down 后停止轮询
        await tester.pump(const Duration(milliseconds: 200));
        final readsAfterDown = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        await tester.pump(const Duration(milliseconds: 500));
        final readsLater = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        expect(readsLater, readsAfterDown, reason: 'server-down 之后轮询应停止');

        // 转入后台 → 回到前台
        // （herdr: 重新验证服务器恢复后重启轮询）
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();

        // 不触发 tmux 树更新（A7）
        expect(
          client.execCommands.any((c) => c.contains('list-panes -a')),
          isFalse,
          reason: 'herdr 下回到前台时也不应启动 _startTreeRefresh',
        );

        // 轮询重启: 下次 read 遇到 server-down 再次停止 + SnackBar 通知
        await tester.pump(const Duration(milliseconds: 300));
        final readsAfterResume = client.execCommands
            .where((c) => c.contains('herdr pane read'))
            .length;
        expect(
          readsAfterResume,
          greaterThan(readsLater),
          reason: '回到前台时应从 server-down 停止状态重启轮询',
        );
        expect(find.byType(SnackBar), findsOneWidget);

        // 推进到 SnackBar 自动关闭（4s）以消化 pending timer
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 750));
      },
    );
    testWidgets(
      'herdr lifecycle: dispose cleans up snapshot cache and ring buffer '
      'without exceptions (T9b)',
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

        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;
        expect(notifier.onReconnectSuccess, isNotNull);

        // 销毁界面时无异常地清理 HerdrSnapshotCache / 环形缓冲区等
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        expect(notifier.onReconnectSuccess, isNull);
        expect(notifier.onDisconnectDetected, isNull);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
