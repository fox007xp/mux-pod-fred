import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_ssh_client.dart';

class _StaticConns extends ConnectionsNotifier {
  @override
  ConnectionsState build() => const ConnectionsState();
}

class _TestSshClient extends FakeSshClient {
  @override
  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required SshConnectOptions options,
    AppLocalizations? l10n,
    bool lightweight = false,
  }) async {
    state = SshConnectionState.connected;
  }
}

Future<void> _pumpForm(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final client = _TestSshClient();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        connectionsProvider.overrideWith(_StaticConns.new),
        connectionFormSshClientFactoryProvider.overrideWith(
          (ref) =>
              () => client,
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ConnectionFormScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _passwordField() => find.byWidgetPredicate(
  (w) => w is EditableText && w.obscureText,
  description: 'password EditableText',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues({});
  });
  tearDown(() => SecureStorageService.setTestValues(null));

  testWidgets('空密码提交报错后，补输密码时错误提示自动消失（无需再次点保存）', (tester) async {
    await _pumpForm(tester);

    await tester.tap(find.text('TEST CONNECTION'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter a password'), findsOneWidget);

    await tester.enterText(_passwordField(), 'secret123');
    await tester.pump();

    expect(
      find.text('Please enter a password'),
      findsNothing,
      reason: '密码已补全后旧的必填错误提示应立即消失',
    );
  });

  testWidgets('空密码占位提示是明确文字而非像已存密码的圆点串', (tester) async {
    await _pumpForm(tester);
    final decorator = find
        .ancestor(of: _passwordField(), matching: find.byType(InputDecorator))
        .first;
    final decoration = tester.widget<InputDecorator>(decorator).decoration;
    final hint = decoration.hintText ?? '';
    expect(hint, isNot(contains('••••')), reason: '密码 hint 不应是一串像已存密码的黑点');
    expect(hint, 'Enter password');
  });
}
