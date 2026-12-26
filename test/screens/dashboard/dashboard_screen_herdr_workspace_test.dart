import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/screens/dashboard/dashboard_screen.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_backend.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

// 展示统一性回归测试：herdr 和 tmux 的 trailing 都是「>」（chevron_right），
// 且不显示 workspace 操作菜单（⋮ / 'Workspace actions'）。

class _MixedActiveSessionsNotifier extends ActiveSessionsNotifier {
  @override
  ActiveSessionsState build() {
    return ActiveSessionsState(
      sessions: [
        ActiveSession(
          connectionId: 'connection-herdr',
          connectionName: 'Herdr Server',
          host: 'localhost',
          sessionName: 'lab-ws1',
          sessionId: 'w1',
          windowCount: 1,
          connectedAt: DateTime(2026, 1, 1),
          backend: MultiplexerBackendKind.herdr,
        ),
        ActiveSession(
          connectionId: 'connection-tmux',
          connectionName: 'Tmux Server',
          host: '192.168.0.10',
          sessionName: 'main',
          sessionId: 'main',
          windowCount: 2,
          connectedAt: DateTime(2026, 1, 2),
          backend: MultiplexerBackendKind.tmux,
        ),
      ],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues(const {});
    addTearDown(() => SecureStorageService.setTestValues(null));
  });

  Future<void> pumpDashboard(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSessionsProvider.overrideWith(
            () => _MixedActiveSessionsNotifier(),
          ),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'herdr/tmux session cards both show chevron_right with no workspace '
    'actions',
    (tester) async {
      await pumpDashboard(tester);

      // herdr 与 tmux 两张卡片都会显示。
      expect(find.text('Herdr Server: lab-ws1'), findsOneWidget);
      expect(find.text('Tmux Server: main'), findsOneWidget);

      // 两张卡片的 trailing 都统一显示为「>」（chevron_right）。
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));

      // workspace 操作菜单已移除。
      expect(find.byTooltip('Workspace actions'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);

      // 两张卡片都不显示额外徽标。
    },
  );
}
