import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/image_transfer_provider.dart';
import 'package:flutter_muxpod/providers/notification_panes_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:flutter_muxpod/widgets/image_transfer_confirm_dialog.dart';

import '../fixtures/tmux/tmux_parser_fixtures.dart';
import 'fake_settings_notifier.dart';
import 'fake_ssh_client.dart';
import 'fake_ssh_notifier.dart';
import 'fake_tmux_notifier.dart';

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
  String? uploadResult;

  @override
  ImageTransferState build() => const ImageTransferState();

  void emit(ImageTransferState next) => state = next;

  @override
  Future<String?> confirmAndUpload({
    required ImageTransferOptions options,
  }) async {
    final result = uploadResult;
    if (result != null) {
      state = ImageTransferState(
        phase: ImageTransferPhase.completed,
        lastUploadedPath: result,
        uploadProgress: 1,
      );
    }
    return result;
  }
}

class _FakeAlertPanesNotifier extends AlertPanesNotifier {
  @override
  AlertPanesState build() => const AlertPanesState();
}

/// TerminalScreen 的测试夹具。
///
/// 通过 ProviderScope 将各 provider 覆盖为 fake，排除网络与
/// SharedPreferences / SecureStorage 的依赖。
class TerminalTestScaffold {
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
    FakeImageTransferNotifier? imageTransferNotifier,
    Connection? connection,
    Map<String, String>? secureStorageValues,
    // 为测试替换 FakeSshClient（模拟延迟与特殊响应）。
    // 未指定时内部自行创建。
    FakeSshClient Function()? clientFactory,
    String? initialPaneId,
    PaneContentReader? paneContentReader,
    // 测试用：注入 herdr caret snapshot reader（仅在设置开启时生效）。
    // 设置关闭时不会触发任何调用或副作用。
    HerdrCaretSnapshotReader? herdrCaretReader,
    // 测试用：注入普通显示的 hyperlink reader（herdr OSC 8
    // 超链接实验功能）。与 herdrCaretReader 走同一路径
    //（仅在设置开启时生效，关闭时无任何调用与副作用）。
    HerdrHyperlinkReader? herdrHyperlinkReader,
    // 测试用：注入滚动模式链接读取的 SSH 边界（helper runner）
    //（herdr OSC 8 超链接实验功能）。与 herdrCaretReader
    // 走同一注入路径（仅设置开启时生效），reader 本体与生产环境一致。
    HerdrScrollbackLinkHelperRunner? herdrScrollbackLinkHelperRunner,
    // 验证 cache TTL 行为用：fake clock（例如 `() => tester.binding.clock.now()`）。
    DateTime Function()? herdrCacheClock,
    // tmuxProvider 的初始状态（用于验证 T9：herdr 会话建立时 stale 的 tmuxProvider
    // 被 clear() 清空的测试；未指定则为空状态）。
    TmuxState tmuxInitialState = const TmuxState(),
    // 实时轮询运行时 pumpAndSettle 不会结束，因此
    // herdr 相关测试设 false 并手动 pump。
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
          sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
          tmuxProvider.overrideWith(
            () => FakeTmuxNotifier(initialState: tmuxInitialState),
          ),
          activeSessionsProvider.overrideWith(
            () => _FakeActiveSessionsNotifier(),
          ),
          terminalDisplayProvider.overrideWith(
            () => _FakeTerminalDisplayNotifier(),
          ),
          imageTransferProvider.overrideWith(
            () => imageTransferNotifier ?? FakeImageTransferNotifier(),
          ),
          alertPanesProvider.overrideWith(() => _FakeAlertPanesNotifier()),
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
            herdrHyperlinkReader: herdrHyperlinkReader,
            herdrScrollbackLinkHelperRunner: herdrScrollbackLinkHelperRunner,
            herdrCacheClock: herdrCacheClock,
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // 仅推进一次连接与首次轮询所需的时长
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
    }
    return client;
  }
}
