import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/navigation/current_tab_provider.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/key_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/home/home_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

import '../../helpers/fake_settings_notifier.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/fake_tmux_notifier.dart';

class _StaticConns extends ConnectionsNotifier {
  @override
  ConnectionsState build() => const ConnectionsState();
}

class _EmptyActive extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() => const ActiveSessionsState();

  @override
  void updateWindowCount(
    String connectionId,
    String sessionName,
    int windowCount, {
    String? sessionId,
  }) {}
}

class _EmptyKeys extends KeysNotifier {
  @override
  KeysState build() => const KeysState();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('在非起始 tab 按系统返回先回起始 Dashboard tab，而不是直接退出首页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues(const {});
    addTearDown(() => SecureStorageService.setTestValues(null));

    final c = ProviderContainer(
      overrides: [
        settingsProvider.overrideWith(
          () => FakeSettingsNotifier(
            settings: const AppSettings(keepScreenOn: false),
          ),
        ),
        connectionsProvider.overrideWith(_StaticConns.new),
        activeSessionsProvider.overrideWith(_EmptyActive.new),
        keysProvider.overrideWith(_EmptyKeys.new),
        sshProvider.overrideWith(
          () => FakeSshNotifier(client: FakeSshClient()),
        ),
        tmuxProvider.overrideWith(
          () => FakeTmuxNotifier(initialState: const TmuxState()),
        ),
      ],
    );
    addTearDown(c.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(c.read(currentTabProvider), 2, reason: '默认起始 tab 是 Dashboard(2)');

    // 切到「服务器」tab (0)
    c.read(currentTabProvider.notifier).setTab(0);
    await tester.pumpAndSettle();
    expect(c.read(currentTabProvider), 0);

    // 模拟系统返回手势/按键
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(
      find.byType(HomeScreen),
      findsOneWidget,
      reason: '首页不应被 pop 掉退出 App',
    );
    expect(c.read(currentTabProvider), 2, reason: '系统返回应先切回起始 Dashboard tab');

    // 在起始 tab 上 PopScope 应允许正常退出
    final popScopes = tester
        .widgetList(find.byWidgetPredicate((w) => w is PopScope))
        .whereType<PopScope>()
        .toList();
    expect(popScopes.any((p) => p.canPop), isTrue);
  });
}
