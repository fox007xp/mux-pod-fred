import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_test_scaffold.dart';

/// 查找标题栏正下方 2px 红色条（仅用于状态显示、不可点击）的 finder。
/// `Container(height: 2, color: ...)` 在构造函数内会
/// 被合并为 `constraints == BoxConstraints.tightFor(height: 2)`。
Finder _disconnectBarFinder() {
  return find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.color == DesignColors.error &&
        w.constraints?.minHeight == 2 &&
        w.constraints?.maxHeight == 2,
  );
}

/// 通信错误面板的 finder。
Finder _commErrorPanelFinder() {
  return find.byKey(const Key('comm_error_panel'));
}

void main() {
  group('TerminalScreen disconnect UI (Issue #118)', () {
    testWidgets(
      'disconnected state shows termDisconnected, Retry and red bar',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        // 迁移到断开状态（isReconnecting = false / isConnected = false）
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.disconnected,
          isReconnecting: false,
        );
        await tester.pump();

        // 右上角指示器: termDisconnected + 重试按钮
        expect(find.text('Disconnected'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // 标题栏正下方的红色条（height 2）
        expect(_disconnectBarFinder(), findsOneWidget);
      },
    );

    testWidgets(
      'provider error transition shows one comm error panel and suppresses '
      'repeats',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        // 首次错误迁移（连接中 → 错误，相当于重连循环）时面板显示 1 次
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: first',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);
        expect(find.text('Connection to the server was lost.'), findsNothing);
        expect(find.text('Connection lost'), findsOneWidget);
        // 操作文案为 termReconnectNow（'Reconnect now'）
        expect(find.text('Reconnect now'), findsOneWidget);

        // 折叠时不显示异常详情（detail）
        expect(find.text('Reconnect failed: first'), findsNothing);

        // 点击展开开关（▾）→ 显示异常详情（detail）
        await tester.tap(find.byIcon(Icons.expand_more));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(
          find.textContaining('Reconnect failed: first', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Connection to the server was lost.',
            findRichText: true,
          ),
          findsOneWidget,
        );

        // 同一 error 再次迁移（值相同）时按迁移条件不会重新显示
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: first',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);

        // 再次失败会更新显示中的详情，不会叠加面板。
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: second',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);
        expect(
          find.textContaining('Reconnect failed: second', findRichText: true),
          findsOneWidget,
        );
        await tester.tap(find.byIcon(Icons.expand_less));
        await tester.pump();
        expect(find.byType(SelectableText), findsNothing);
        expect(find.byIcon(Icons.expand_more), findsOneWidget);
      },
    );

    testWidgets(
      'continuous failure does not re-show panel after the error-null cycle '
      '(reviewer R1-1)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        // 重连循环第 1 个周期: 失败（设置 error）→ 面板 1 次
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: boom',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);
        expect(find.textContaining('Reconnect failed: boom'), findsNothing);

        // 相当于 reconnect(): isReconnecting 保持不变，只把 error 清为 null
        // （SshState.copyWith 会无条件写入 error，所以 error 消失）
        notifier.state = notifier.state.copyWith(
          error: null,
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);

        // 相同文案再次失败（下一个退避周期）→ 不重新显示
        // （抑制状态只在真正恢复时重置）
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: boom',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);

        // 真正恢复（isConnected）时抑制状态被重置，显示中的
        // 面板也会自动关闭（推进退场动画所需的时间）。
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.connected,
          error: null,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(_commErrorPanelFinder(), findsNothing);

        // 恢复后再次断开会再通知 1 次。旧实现（error == null 时
        // 重置）对相同文案仍保留限流、不会再次通知，
        // 因此可通过该验证识别出修复版。
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: boom',
          isReconnecting: true,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);
        // detail 处于折叠状态，因此只显示正文
        expect(find.textContaining('Reconnect failed: boom'), findsNothing);
        expect(find.text('Reconnect now'), findsOneWidget);
      },
    );

    testWidgets(
      'initial connection failure shows only the existing comm error panel '
      '(reviewer R1-2)',
      (tester) async {
        // 用不存在的连接 ID 让初始连接失败（模拟真实代码的
        // _connectAndSetup → _showErrorSnackBar 路径）。
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connectionId: 'no-such-conn',
        );

        // 只有 1 个既有错误面板（操作统一为“立即重连”）
        expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);
        expect(find.text('Reconnect now'), findsOneWidget);

        // provider 侧初始连接失败的状态迁移（connecting → error、
        // （以前这里还有额外的 Toast 显示条件）
        final notifier =
            ProviderScope.containerOf(
                  tester.element(find.byType(TerminalScreen)),
                ).read(sshProvider.notifier)
                as FakeSshNotifier;

        // 相当于指示器的 Retry（reconnectNow）: previous 仍为 hasError 时
        // 再次失败 → 因本次新增条件（previous.hasError）Toast 显示 1 次
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: B',
          isReconnecting: false,
        );
        await tester.pump();
        expect(_commErrorPanelFinder(), findsOneWidget);
        // detail 处于折叠状态，因此不显示异常文案
        expect(find.textContaining('Reconnect failed: B'), findsNothing);
        expect(find.text('Reconnect now'), findsOneWidget);
      },
    );

    testWidgets('connected state hides the red bar', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      final notifier = container.read(sshProvider.notifier) as FakeSshNotifier;

      // 连接中（isConnected）不显示红色条
      expect(_disconnectBarFinder(), findsNothing);

      // 断开时显示，连接恢复后消失
      notifier.state = notifier.state.copyWith(
        connectionState: SshConnectionState.disconnected,
      );
      await tester.pump();
      expect(_disconnectBarFinder(), findsOneWidget);

      notifier.state = notifier.state.copyWith(
        connectionState: SshConnectionState.connected,
        error: null,
      );
      await tester.pump();
      expect(_disconnectBarFinder(), findsNothing);
    });

    testWidgets(
      'reconnect countdown shows compact Ns (C) and updates every second',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        // 自动重连等待中（nextRetryAt 在未来）: 以倒计时形式显示，
        // 不出现“Reconnecting”字样（只在连接处理中才出现）。
        notifier.state = notifier.state.copyWith(
          isReconnecting: true,
          reconnectAttempt: 3,
          nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
        );
        await tester.pump();
        expect(find.text('5s (3)'), findsOneWidget);
        // 指示器一侧不出现“Reconnecting”显示（仅连接处理中）
        expect(find.text('Reconnecting (3)'), findsNothing);

        // 经过 1 秒倒计时减少（无 state 迁移，每秒更新）
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('4s (3)'), findsOneWidget);

        // 等待结束 → 回到连接处理中的显示（计数器为 0 后隐藏）
        await tester.pump(const Duration(seconds: 5));
        expect(find.text('Reconnecting (3)'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping the reconnecting indicator toggles the reconnect panel',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        notifier.state = notifier.state.copyWith(
          isReconnecting: true,
          reconnectAttempt: 2,
          nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
        );
        await tester.pump();

        // 点击等待中的指示器 → 显示详情面板（倒计时 + 尝试次数）
        await tester.tap(find.text('5s (2)'));
        await tester.pump();
        expect(find.text('Reconnecting'), findsOneWidget);
        expect(find.text('Next reconnect'), findsOneWidget);
        expect(find.text('5s'), findsOneWidget);
        expect(find.text('Reconnect attempts'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        expect(
          find.text(
            'Will retry automatically until the connection is restored',
          ),
          findsOneWidget,
        );

        final panel = find.text('Next reconnect');
        final indicator = find.text('5s (2)');
        expect(
          tester.getTopLeft(panel).dy,
          greaterThan(tester.getBottomLeft(indicator).dy),
        );
        // 被终端遮挡时，命中测试无法到达面板。
        expect(panel.hitTestable(), findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('4s'), findsOneWidget);

        // 面板保持打开，10 秒后自动关闭
        await tester.pump(const Duration(seconds: 10));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Reconnecting'), findsNothing);
        expect(find.text('Next reconnect'), findsNothing);
      },
    );

    testWidgets('error panel fades and slides up, then slides down on close', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(tester);
      final notifier =
          ProviderScope.containerOf(
                tester.element(find.byType(TerminalScreen)),
              ).read(sshProvider.notifier)
              as FakeSshNotifier;
      notifier.state = notifier.state.copyWith(
        connectionState: SshConnectionState.error,
        error: 'SocketException: test failure',
        isReconnecting: true,
      );
      await tester.pump();
      final panel = _commErrorPanelFinder();
      final fade = find
          .ancestor(of: panel, matching: find.byType(FadeTransition))
          .first;
      double opacity() => tester.widget<FadeTransition>(fade).opacity.value;
      final startingY = tester.getTopLeft(panel).dy;
      expect(opacity(), 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(), inExclusiveRange(0, 1));
      expect(tester.getTopLeft(panel).dy, lessThan(startingY));
      await tester.pump(const Duration(milliseconds: 200));
      final settledY = tester.getTopLeft(panel).dy;
      expect(opacity(), 1);
      await tester.tap(
        find.descendant(of: panel, matching: find.byIcon(Icons.close)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(panel, findsOneWidget);
      expect(tester.getTopLeft(panel).dy, greaterThan(settledY));
      await tester.pump(const Duration(milliseconds: 200));
      expect(panel, findsNothing);
    });

    testWidgets('reconnect tooltip fades in and out without sliding', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(tester);
      final notifier =
          ProviderScope.containerOf(
                tester.element(find.byType(TerminalScreen)),
              ).read(sshProvider.notifier)
              as FakeSshNotifier;
      notifier.state = notifier.state.copyWith(
        isReconnecting: true,
        reconnectAttempt: 2,
        nextRetryAt: DateTime.now().add(const Duration(seconds: 30)),
      );
      await tester.pump();
      final indicator = find.text('30s (2)');
      await tester.tap(indicator);
      await tester.pump();
      final label = find.text('Next reconnect');
      final fade = find
          .ancestor(of: label, matching: find.byType(FadeTransition))
          .first;
      double opacity() => tester.widget<FadeTransition>(fade).opacity.value;
      expect(opacity(), 0);
      final position = tester.getTopLeft(label);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(), inExclusiveRange(0, 1));
      expect(tester.getTopLeft(label), position);
      await tester.pump(const Duration(milliseconds: 200));
      expect(opacity(), 1);
      await tester.tap(indicator);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(label, findsOneWidget);
      expect(opacity(), inExclusiveRange(0, 1));
      expect(tester.getTopLeft(label), position);
      await tester.pump(const Duration(milliseconds: 200));
      expect(label, findsNothing);
    });

    testWidgets(
      'comm error panel auto-closes when auto-reconnect restores connection',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TerminalScreen)),
        );
        final notifier =
            container.read(sshProvider.notifier) as FakeSshNotifier;

        // 检测到断开 → 显示断开面板
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.error,
          error: 'Reconnect failed: first',
          isReconnecting: true,
        );
        await tester.pump();
        expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);

        // 自动重连恢复 → 显示中的面板自动关闭
        notifier.state = notifier.state.copyWith(
          connectionState: SshConnectionState.connected,
          error: null,
          isReconnecting: false,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byKey(const Key('comm_error_panel')), findsNothing);
      },
    );
  });
}
