// Repro: 缺陷 5 TestConnection 时显示“Readonly”（已修复）
//
// 缺陷内容:
// - connection_form_screen.dart: herdr 连接测试成功时的 SnackBar 显示
//   'Connection successful! Herdr is available (read-only).'
// - 该文案在 0da0db9 作为 read-only 时期的措辞加入，2c8f02b 放开 mutation 时
//   漏了更新
//
// 修复: 迁移到 l10n（connTestSuccessHerdr）后与 tmux 统一为
// 'Connection successful! Herdr is available.'。
// 本测试作为断言修复后正确行为的回归守卫保留。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../helpers/fake_ssh_client.dart';

const _kHerdrStatusOk =
    '{"client":{"version":"0.7.5","protocol":17},"server":{"status":"running",'
    '"running":true,"version":"0.7.5","protocol":17,"compatible":true,'
    '"socket":"/tmp/herdr.sock"},"update":{}}';

class _FakeConnectionsNotifier extends ConnectionsNotifier {
  @override
  ConnectionsState build() => const ConnectionsState();
}

class _TestSshClient extends FakeSshClient {
  _TestSshClient() {
    execOutputs = {'tmux -V': 'tmux 3.4'};
    state = SshConnectionState.connected;
  }

  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    bool lightweight = false,
    AppLocalizations? l10n,
  }) async {
    state = SshConnectionState.connected;
  }
}

Future<_TestSshClient> _pumpForm(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final connections = _FakeConnectionsNotifier();
  final fakeClient = _TestSshClient();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionsProvider.overrideWith(() => connections),
        connectionFormSshClientFactoryProvider.overrideWith(
          (ref) =>
              () => fakeClient,
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectionFormScreen(connectionId: null),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fakeClient;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues({});
  });

  group('Repro BUG-5: TestConnection 成功时不显示 "(read-only)"（确认修复）', () {
    testWidgets('herdr 连接测试成功的 SnackBar 中不含 "(read-only)"', (tester) async {
      final client = await _pumpForm(tester);
      client.execOutputs['herdr status --json'] = _kHerdrStatusOk;

      // 在输入名称前先选择开关
      await tester.tap(find.text('Herdr'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), 'Herdr Host');
      await tester.enterText(find.byType(TextFormField).at(1), 'host');
      await tester.enterText(find.byType(TextFormField).at(3), 'user');
      await tester.enterText(
        find.byType(TextFormField).at(4),
        '/usr/local/bin/herdr',
      );
      await tester.enterText(find.byType(TextFormField).at(6), 'password');
      await tester.pump();

      await tester.tap(find.text('TEST CONNECTION'));
      await tester.pumpAndSettle();

      // 修复后: 与 tmux 统一，显示 l10n.connTestSuccessHerdr 的文案
      expect(
        find.text('Connection successful! Herdr is available.'),
        findsOneWidget,
        reason: '应显示 l10n.connTestSuccessHerdr 的文案',
      );
      expect(find.textContaining('read-only'), findsNothing);
    });

    testWidgets('tmux 连接测试成功的 SnackBar 中不含 "(read-only)"（对照比较）', (
      tester,
    ) async {
      await _pumpForm(tester);

      await tester.enterText(find.byType(TextFormField).at(0), 'Test');
      await tester.enterText(find.byType(TextFormField).at(1), 'host');
      await tester.enterText(find.byType(TextFormField).at(3), 'user');
      await tester.enterText(
        find.byType(TextFormField).at(4),
        '/usr/local/bin/tmux',
      );
      await tester.enterText(find.byType(TextFormField).at(6), 'password');
      await tester.pump();

      await tester.tap(find.text('TEST CONNECTION'));
      await tester.pumpAndSettle();

      expect(
        find.text('Connection successful! tmux is available.'),
        findsOneWidget,
      );
      expect(find.textContaining('read-only'), findsNothing);
    });
  });
}
