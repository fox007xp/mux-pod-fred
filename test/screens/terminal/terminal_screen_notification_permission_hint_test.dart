// 审计项 15：前台服务因通知权限被拒而没启动时，终端页提示一次；后台模式为
// "优先省电"时不提示。前台服务的启动结果、通知权限、后台模式都由替身给定，
// 不碰真实的平台通道。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_connection_orchestrator.dart';
import 'package:flutter_muxpod/services/background/power_policy.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_parity_pump.dart';

/// 提示文案（测试环境的 MaterialApp 用英文）。
final _hint = find.text(
  lookupAppLocalizations(const Locale('en')).notifPermissionDenied,
);

/// connect() 直接当作成功的 fake，用来让终端完成初始化。
class _ConnectOkClient extends FakeSshClient {
  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    AppLocalizations? l10n,
    bool lightweight = false,
  }) async {
    setConnected(SshConnectionState.connected);
  }
}

/// 把 connectWithoutShell 交给真实的 [SshConnectionOrchestrator]：前台服务
/// 启动失败，通知权限与后台模式由参数给定。
class _HintSshNotifier extends FakeSshNotifier {
  _HintSshNotifier(
    FakeSshClient client, {
    required this.mode,
    required this.granted,
  }) : super(client: client);

  final BackgroundMode mode;
  final bool granted;

  late final SshConnectionOrchestrator _orchestrator =
      SshConnectionOrchestrator(
        getState: () => state,
        updateState: (transform) => state = transform(state),
        requestReconnect: () async => false,
        shouldScheduleNextAttempt: () => false,
        onLastConnected: (_) {},
        startForeground: (_, _, _) async => false,
        stopForeground: () async {},
        currentBackgroundMode: () => mode,
        hasNotificationPermission: () async => granted,
        clientFactory: () => client!,
      );

  @override
  Future<void> connectWithoutShell(
    Connection connection,
    SshConnectOptions options,
  ) => _orchestrator.connectWithoutShell(connection, options);

  /// 连接之后的一次无关状态更新（相当于更新会话标题）。
  void touchState() {
    state = state.copyWith(sessionTitle: 'title');
  }
}

void main() {
  Future<_HintSshNotifier> pump(
    WidgetTester tester, {
    required BackgroundMode mode,
    required bool granted,
  }) async {
    late final _HintSshNotifier notifier;
    await TerminalParityPump.pumpTerminalScreen(
      tester,
      clientFactory: _ConnectOkClient.new,
      sshNotifierFactory: (client) =>
          notifier = _HintSshNotifier(client, mode: mode, granted: granted),
    );
    return notifier;
  }

  testWidgets(
    'a denied notification permission with connection priority shows the hint once',
    (tester) async {
      final notifier = await pump(
        tester,
        mode: BackgroundMode.connection,
        granted: false,
      );
      expect(_hint, findsOneWidget);

      // 提示还显示着的时候来一次无关的状态更新（相当于更新会话标题）。它带着
      // 同一个标志，不能再弹一条。
      await tester.pump(const Duration(seconds: 2));
      notifier.touchState();
      await tester.pump();

      // 提示显示 8 秒，连入场动画在内约 8.5 秒后才消失，所以 5.5 秒时第一条还在。
      await tester.pump(const Duration(seconds: 3, milliseconds: 500));
      expect(_hint, findsOneWidget);

      // 过了 8 秒提示消失。要是 2 秒处又弹了一条（排队或替换），它在 10.5 秒
      // 时还在显示。
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(_hint, findsNothing);
    },
  );

  testWidgets('power saving mode shows no hint', (tester) async {
    await pump(tester, mode: BackgroundMode.powerSaving, granted: false);

    expect(_hint, findsNothing);
  });

  testWidgets('a granted permission shows no hint', (tester) async {
    await pump(tester, mode: BackgroundMode.connection, granted: true);

    expect(_hint, findsNothing);
  });
}
