// 审计项 11：通信错误面板被用户关掉后，错误内容变化（新的失败）时再弹一次；
// 重连详情面板提供"立即重连"。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/reconnect_detail_panel.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_parity_pump.dart';
import '../../helpers/terminal_test_scaffold.dart';

final _panel = find.byKey(const Key('comm_error_panel'));

Finder get _closeButton =>
    find.descendant(of: _panel, matching: find.byIcon(Icons.close));

/// 记录"立即重连"调用次数的 notifier。
class _RetryCountingSshNotifier extends FakeSshNotifier {
  _RetryCountingSshNotifier({super.client});

  int reconnectNowCalls = 0;

  @override
  Future<bool> reconnectNow() async {
    reconnectNowCalls++;
    return true;
  }
}

/// 推进到通信错误面板的淡入或淡出动画（250ms）结束。
Future<void> _settlePanel(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('a failure with a new error shows the panel again after the user '
      'closed it', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(tester);
    final notifier =
        ProviderScope.containerOf(
              tester.element(find.byType(TerminalScreen)),
            ).read(sshProvider.notifier)
            as FakeSshNotifier;

    // 第一次失败：面板弹出。
    notifier.state = notifier.state.copyWith(
      connectionState: SshConnectionState.error,
      error: 'Reconnect failed: first',
      isReconnecting: true,
    );
    await _settlePanel(tester);
    expect(_panel, findsOneWidget);

    // 用户点 × 关掉面板。
    await tester.tap(_closeButton);
    await _settlePanel(tester);
    expect(_panel, findsNothing);

    // 两次重试之间 error 先被清空（SshState.copyWith 不保留 error）。
    notifier.state = notifier.state.copyWith(error: null, isReconnecting: true);
    await tester.pump();
    expect(_panel, findsNothing);

    // 新的失败：错误内容变了，面板再弹一次，详情是新错误。
    notifier.state = notifier.state.copyWith(
      connectionState: SshConnectionState.error,
      error: 'Reconnect failed: permission denied',
      isReconnecting: true,
    );
    await _settlePanel(tester);
    expect(_panel, findsOneWidget);
    expect(find.text('Reconnect failed'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pump();
    expect(
      find.textContaining(
        'Reconnect failed: permission denied',
        findRichText: true,
      ),
      findsOneWidget,
    );
  });

  testWidgets('the same failure repeating keeps the closed panel closed', (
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
      error: 'Reconnect failed: first',
      isReconnecting: true,
    );
    await _settlePanel(tester);
    expect(_panel, findsOneWidget);

    // 用户点 × 关掉面板。退场动画期间旧面板还在，再点一次 × 也不该有副作用。
    await tester.tap(_closeButton);
    await tester.pump();
    expect(_closeButton.hitTestable(), findsOneWidget);
    await tester.tap(_closeButton);
    await _settlePanel(tester);
    expect(_panel, findsNothing);

    // 自动重试再次失败，错误内容和刚才一样：面板保持关闭。
    notifier.state = notifier.state.copyWith(error: null, isReconnecting: true);
    await tester.pump();
    notifier.state = notifier.state.copyWith(
      connectionState: SshConnectionState.error,
      error: 'Reconnect failed: first',
      isReconnecting: true,
    );
    await _settlePanel(tester);
    expect(_panel, findsNothing);
  });

  testWidgets(
    'Reconnect now in the reconnect detail panel reconnects immediately',
    (tester) async {
      late final _RetryCountingSshNotifier notifier;
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        sshNotifierFactory: (client) =>
            notifier = _RetryCountingSshNotifier(client: client),
      );

      // 自动重连在退避等待中：点标题栏的倒计时打开详情面板。
      notifier.state = notifier.state.copyWith(
        isReconnecting: true,
        reconnectAttempt: 2,
        nextRetryAt: DateTime.now().add(const Duration(seconds: 5)),
      );
      await tester.pump();
      await tester.tap(find.text('5s (2)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final retry = find.descendant(
        of: find.byType(ReconnectDetailPanel),
        matching: find.text('Reconnect now'),
      );
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pump();
      expect(notifier.reconnectNowCalls, 1);
    },
  );
}
