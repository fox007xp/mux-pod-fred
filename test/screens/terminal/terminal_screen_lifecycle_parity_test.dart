// P4 回归测试（一致性）：锁定既有测试未覆盖的「deactivate 断开、App 生命周期、
// 错误 Retry」的原有行为。
//
// 针对的修正（P4 独立评审指出）：
// - NG-2：deactivate 时断开 SSH（即使因 popUntil 等被 pop）
// - NG-4：inactive → 600ms 宽限后恢复后台；paused / hidden → 立即恢复；
//   resumed → 若有后台恢复标记则强制重新 fit（TERM-RESIZE-001）
// - NG-5：错误界面的 Retry 重新执行连接流程（connectAndSetup）
//   （#125 断开体验整合后，由通信错误面板的「Reconnect now」承担同等入口）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/services/ssh/ssh_authentication_error.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart'
    show SshConnectOptions, SshConnectionState;

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_parity_pump.dart';

/// 用于观测 deactivate 断开的计数 notifier。
class _CountingSshNotifier extends FakeSshNotifier {
  _CountingSshNotifier();

  int checkConnectionCalls = 0;
  int disconnectCalls = 0;
  int connectCalls = 0;

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) async {
    connectCalls++;
    // // 认证错误：复现 SSH 连接阶段失败（而非读密钥阶段失败）的情况，
    //     // 使 Retry 重跑能体现在连接调用次数上。
    throw SshAuthenticationError(
      'Private key is not readable. Please re-import the key.',
    );
  }

  @override
  bool checkConnection() {
    checkConnectionCalls++;
    return client?.isConnected ?? false;
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    // // 在 ProviderScope 销毁后（pop 后异步完成）才触发，因此只记录无副作用的计数，
    //     // 避免触发写 state 导致的 UnmountedRefException。
    (client as FakeSshClient?)?.setConnected(SshConnectionState.disconnected);
  }
}

void main() {
  group('P4 parity：deactivate 与生命周期（NG-2/NG-4）', () {
    testWidgets('deactivate（pop）时断开 SSH 连接（checkConnection → disconnect）', (
      tester,
    ) async {
      final ssh = _CountingSshNotifier();
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        sshNotifierFactory: (client) {
          ssh.client = client;
          return ssh;
        },
      );

      final client = ssh.client;
      expect(client?.isConnected, isTrue);

      // // 从路由 pop（卸载 widget）→ deactivate → restore → 断开
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump();

      expect(ssh.checkConnectionCalls, greaterThanOrEqualTo(1));
      expect(ssh.disconnectCalls, 1);
      expect(client?.isConnected, isFalse);
    });

    testWidgets('inactive 在 600ms 宽限后执行后台恢复，在此之前不执行', (tester) async {
      final client = await TerminalParityPump.pumpTerminalScreen(
        tester,
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'autoResize',
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      int restores() => client.restoreWindowCommands.length;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      // // 不足 600ms 时不恢复
      await tester.pump(const Duration(milliseconds: 599));
      expect(restores(), 0, reason: '在 600ms 宽限前不恢复');

      // // 满 600ms 后恢复
      await tester.pump(const Duration(milliseconds: 100));
      expect(restores(), greaterThan(0), reason: '满 600ms 后恢复后台');
    });

    testWidgets('inactive 提前恢复（resumed）会取消后台恢复', (tester) async {
      final client = await TerminalParityPump.pumpTerminalScreen(
        tester,
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'autoResize',
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      int restores() => client.restoreWindowCommands.length;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 100));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      // // 宽限定时器被取消，恢复未执行
      await tester.pump(const Duration(milliseconds: 700));
      expect(restores(), 0, reason: '提前回到前台后取消后台恢复');
    });

    testWidgets('paused 不等待宽限立即执行后台恢复', (tester) async {
      final client = await TerminalParityPump.pumpTerminalScreen(
        tester,
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'autoResize',
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      int restores() => client.restoreWindowCommands.length;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 50));

      expect(restores(), greaterThan(0), reason: 'paused 立即恢复');
    });

    testWidgets('resumed 在存在后台恢复标记时强制重新 fit', (tester) async {
      final client = await TerminalParityPump.pumpTerminalScreen(
        tester,
        settings: const AppSettings(
          keepScreenOn: false,
          adjustMode: 'autoResize',
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      int resizeWindows() => client.execCommands
          .where((c) => c.contains('resize-window') && !c.contains('-A'))
          .length;
      final before = resizeWindows();
      expect(before, greaterThanOrEqualTo(1), reason: '已发出初始 autoResize');

      // // paused → 恢复（置位标记）→ resumed → 强制重新 fit
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 50));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        resizeWindows(),
        greaterThan(before),
        reason: '回到前台后强制重新 fit（TERM-RESIZE-001）',
      );
    });
  });

  group('P4 parity：错误 Retry（NG-5）', () {
    testWidgets('认证错误显示通信错误面板，点击 Reconnect now 重新执行连接流程', (tester) async {
      // // 认证错误（connect 阶段抛 SshAuthenticationError）→ 通信错误面板
      final keyConnection = Connection(
        id: 'test-conn',
        name: 'KeyAuth',
        host: 'testhost',
        port: 22,
        username: 'user',
        authMethod: 'password',
        createdAt: DateTime(2025, 1, 1),
      );
      final notifier = _CountingSshNotifier();
      await TerminalParityPump.pumpTerminalScreen(
        tester,
        connection: keyConnection,
        settings: const AppSettings(keepScreenOn: false),
        sshNotifierFactory: (_) => notifier,
      );

      // // #125：不再用 SnackBar，改用屏幕下方的通信错误面板提示。
      expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);

      // // 展开面板可查看异常详情（密钥无法读取）。
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      expect(
        find.textContaining('Private key is not readable', findRichText: true),
        findsWidgets,
      );

      // // Reconnect now → 重新执行 connectAndSetup（不仅仅是恢复轮询）。
      final before = notifier.connectCalls;
      await tester.tap(find.text('Reconnect now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        notifier.connectCalls,
        greaterThan(before),
        reason: 'Reconnect now 重新执行了连接流程',
      );
      expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);
    });
  });
}
