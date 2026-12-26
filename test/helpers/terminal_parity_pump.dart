// 仅供 P4 回归测试使用的最小 pump 辅助函数。
//
// 现有 `test/helpers/terminal_test_scaffold.dart` 把 override 固定写死了。
// P4 回归测试（下载 SnackBar / deactivate 断连）需要用自定义 notifier 替换 downloadProvider /
// sshProvider，因此复制了 scaffold 主体使其支持注入「额外 override」（新文件，未改动原文件）。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/providers/image_transfer_provider.dart';
import 'package:flutter_muxpod/providers/notification_panes_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot_reader.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

import '../fixtures/tmux/tmux_parser_fixtures.dart';
import 'fake_settings_notifier.dart';
import 'fake_ssh_client.dart';
import 'fake_ssh_notifier.dart';
import 'fake_tmux_notifier.dart';

/// 与 `TerminalTestScaffold.pumpTerminalScreen` 等效的 pump 方式，
/// 但额外支持通过 `extraOverrides` 覆盖更多 provider。
///
/// 参数与 scaffold 保持兼容（按需继承了其中一部分）。
class TerminalParityPump {
  static Future<FakeSshClient> pumpTerminalScreen(
    WidgetTester tester, {
    String connectionId = 'test-conn',
    String? sessionName,
    String? sessionId,
    int? lastWindowIndex,
    String? lastPaneId,
    String? deepLinkWindowName,
    int? deepLinkPaneIndex,
    AppSettings settings = const AppSettings(keepScreenOn: false),
    Map<String, String> execOutputs = const {},
    Map<String, int> execExitCodes = const {},
    Map<String, List<String>> execOutputQueues = const {},
    Map<String, Exception> execExceptions = const {},
    Connection? connection,
    Map<String, String>? secureStorageValues,
    FakeSshClient Function()? clientFactory,
    // 用于观测 deactivate 断开行为的测试：替换 SSH notifier。
    SshNotifier Function(FakeSshClient client)? sshNotifierFactory,
    String? initialPaneId,
    PaneContentReader? paneContentReader,
    HerdrCaretSnapshotReader? herdrCaretReader,
    DateTime Function()? herdrCacheClock,
    TmuxState tmuxInitialState = const TmuxState(),
    bool settle = true,
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const secureStorageChannel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (_) async => null);

    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues(secureStorageValues ?? const {});
    addTearDown(() => SecureStorageService.setTestValues(null));

    final client = clientFactory != null ? clientFactory() : FakeSshClient();
    client.execOutputs = {
      'tmux -V': 'tmux 3.4',
      'list-panes -a': kFullTreeOutput,
      'capture-pane': 'hello\n1,2,80,24\n',
      'display-message -p': '1 2 80 24',
      ...execOutputs,
    };
    client.execExitCodes = execExitCodes;
    client.execExceptions = execExceptions;
    client.execOutputQueues.addAll({
      for (final entry in execOutputQueues.entries)
        entry.key: List<String>.of(entry.value),
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => FakeSettingsNotifier(settings: settings),
          ),
          connectionsProvider.overrideWith(
            () => _FakeConnectionsNotifier(connection: connection),
          ),
          sshProvider.overrideWith(
            () => sshNotifierFactory != null
                ? sshNotifierFactory(client)
                : FakeSshNotifier(client: client),
          ),
          tmuxProvider.overrideWith(
            () => FakeTmuxNotifier(initialState: tmuxInitialState),
          ),
          activeSessionsProvider.overrideWith(
            () => _FakeActiveSessionsNotifier(),
          ),
          terminalDisplayProvider.overrideWith(
            () => _FakeTerminalDisplayNotifier(),
          ),
          imageTransferProvider.overrideWith(() => FakeImageTransferNotifier()),
          alertPanesProvider.overrideWith(() => _FakeAlertPanesNotifier()),
          downloadProvider.overrideWith(() => _IdleDownloadNotifier()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TerminalScreen(
            connectionId: connectionId,
            sessionName: sessionName,
            sessionId: sessionId,
            lastWindowIndex: lastWindowIndex,
            lastPaneId: lastPaneId,
            deepLinkWindowName: deepLinkWindowName,
            deepLinkPaneIndex: deepLinkPaneIndex,
            initialPaneId: initialPaneId,
            paneContentReader: paneContentReader,
            herdrCaretReader: herdrCaretReader,
            herdrCacheClock: herdrCacheClock,
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
    }
    return client;
  }
}

class _FakeConnectionsNotifier extends ConnectionsNotifier {
  _FakeConnectionsNotifier({this.connection});

  final Connection? connection;

  @override
  ConnectionsState build() => const ConnectionsState();

  @override
  Connection? getById(String id) {
    if (connection?.id == id) return connection;
    if (id == 'test-conn') {
      return Connection(
        id: id,
        name: 'Test',
        host: 'testhost',
        port: 22,
        username: 'user',
        createdAt: DateTime(2025, 1, 1),
      );
    }
    return null;
  }

  @override
  Future<void> updateLastConnected(String id) async {}
}

class _FakeActiveSessionsNotifier extends ActiveSessionsNotifier {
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

class _FakeTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 800.0,
    calculatedFontSize: 14.0,
  );
}

class FakeImageTransferNotifier extends ImageTransferNotifier {
  @override
  ImageTransferState build() => const ImageTransferState();
}

class _FakeAlertPanesNotifier extends AlertPanesNotifier {
  @override
  AlertPanesState build() => const AlertPanesState();
}

/// 用于驱动下载进度上报的最小 notifier（验证 NG-1 回归用）。
class _IdleDownloadNotifier extends DownloadNotifier {
  @override
  DownloadState build() => const DownloadState();

  void emit(DownloadState next) => state = next;
}
