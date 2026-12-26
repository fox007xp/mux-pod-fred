/// [TerminalScrollFollowController.onViewportSettled]（herdr OSC 8
/// 超链接、滚动模式下读取链接的通知）的 widget 测试。
///
/// [TerminalViewportPort] 是通过 `GlobalKey<AnsiTextViewState>` 实现的中立
/// seam（是具体类，不是 interface），没有 `AnsiTextView` 的
/// 真实实例时 `visibleLineRange()` 没有意义。因此
/// 不用纯 unit test，而是用 pump 了真实 `AnsiTextView` 的 widget test
/// 来验证（与 `test/screens/terminal/helpers/ansi_link_tap_harness.dart`
/// 结构相同）。
///
/// [TerminalScrollFollowController] 本身可以直接调用 `onScrollNotification`，
/// 所以不经过真实的 `NotificationListener`，而是传入合成的
/// [ScrollEndNotification] 来验证。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_input_ports.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_scroll_follow_controller.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_viewport_port.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/tmux/pane_navigator.dart'
    show SwipeDirection;

import '../../../helpers/fake_settings_notifier.dart';

class _FixedTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 400.0,
    calculatedFontSize: 14.0,
  );
}

class _FakeScrollbackPort implements TerminalScrollbackPort {
  _FakeScrollbackPort(this._content);

  String _content;

  /// 测试可替换的捕获 identity（默认是非 null 的固定值）。
  Object? identityToCapture = Object();

  @override
  bool get canRead => true;
  @override
  String get displayedContent => _content;
  @override
  int get displayedPaneWidth => 80;
  @override
  int get displayedPaneHeight => 24;
  @override
  PaneCaret? get displayedCaret => null;
  @override
  int get scrollbackLimit => 10000;
  @override
  Object? captureTargetIdentity() => identityToCapture;
  @override
  Future<String?> readScrollbackContent() async => _content;
  @override
  void setDisplayedContent(String content) => _content = content;
}

class _FakeValidator implements TerminalTargetIdentityValidator {
  bool current = true;
  @override
  bool isCurrent(Object? identity) => current;
}

class _FakeNavigationPort implements TerminalNavigationPort {
  @override
  bool get isHerdr => false;
  @override
  Future<void> selectAdjacentPane(
    SwipeDirection direction, {
    required bool invert,
  }) async {}
  @override
  Map<SwipeDirection, bool>? navigableDirections({required bool invert}) =>
      null;
  @override
  Future<void> focusPaneDirection(SwipeDirection direction) async {}
}

class _FakeHost implements TerminalInputHost {
  bool mounted = true;
  bool disposed = false;
  @override
  bool get isMounted => mounted;
  @override
  bool get isDisposed => disposed;
  @override
  void markNeedsBuild() {}
  @override
  void showScrollToBottomButton() {}
  @override
  void notifyInputQueueFull() {}
  @override
  void notifyMultilineNeedsConnection() {}
  @override
  void notifyHerdrInvalidKey() {}
  @override
  void notifyInputSendFailed() {}
}

typedef _SettledEvent = ({
  ({Object? identity, int generation}) snapshotIdentity,
  int lineCount,
  ({int top, int bottom}) visibleRange,
});

/// 用 [manyLines] 行文本 pump `AnsiTextView`，并返回真实的
/// `GlobalKey<AnsiTextViewState>`（这样 `visibleLineRange()` 才能反映真实的
/// 滚动位置）。
Future<GlobalKey<AnsiTextViewState>> pumpScrollableAnsiTextView(
  WidgetTester tester, {
  required String text,
  GlobalKey<AnsiTextViewState>? key,
}) async {
  final resolvedKey = key ?? GlobalKey<AnsiTextViewState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          () => FakeSettingsNotifier(
            settings: const AppSettings(
              keepScreenOn: false,
              adjustMode: 'manual',
              fontSize: 14.0,
            ),
          ),
        ),
        terminalDisplayProvider.overrideWith(
          () => _FixedTerminalDisplayNotifier(),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SizedBox(
            height: 400.0,
            child: Consumer(
              builder: (context, ref, _) => AnsiTextView(
                key: resolvedKey,
                text: text,
                paneWidth: 80,
                paneHeight: 24,
                mode: TerminalMode.select,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return resolvedKey;
}

/// 构造满足被测条件 `metrics.axis == Axis.vertical` 的合成
/// [ScrollEndNotification]（只是为了让 `onScrollNotification` 的轴守卫
/// 放行的最小结构。`pixels`/`viewportDimension` 的值本身
/// 不用于 `_notifyViewportSettled` 的判定。真实的可见范围由
/// `viewport.visibleLineRange()` 从真实 widget 的滚动位置算出）。
ScrollEndNotification syntheticVerticalScrollEnd(BuildContext context) {
  return ScrollEndNotification(
    context: context,
    metrics: FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 1000,
      pixels: 500,
      viewportDimension: 400,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1.0,
    ),
  );
}

void main() {
  testWidgets('select 模式下停止滚动时 onViewportSettled 被调用 1 次', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    final key = await pumpScrollableAnsiTextView(tester, text: manyLines);
    final context = tester.element(find.byType(AnsiTextView));

    final events = <_SettledEvent>[];
    final controller = TerminalScrollFollowController(
      scrollback: _FakeScrollbackPort(manyLines),
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    controller.onScrollNotification(syntheticVerticalScrollEnd(context));
    await tester.pumpAndSettle();

    expect(events, hasLength(1));
    expect(events.single.lineCount, 200);
    expect(
      events.single.visibleRange.top,
      lessThanOrEqualTo(events.single.visibleRange.bottom),
    );
    expect(events.single.snapshotIdentity.identity, isNotNull);
  });

  testWidgets('normal 模式下不调用 onViewportSettled', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    final key = await pumpScrollableAnsiTextView(tester, text: manyLines);
    final context = tester.element(find.byType(AnsiTextView));

    final events = <_SettledEvent>[];
    final controller = TerminalScrollFollowController(
      scrollback: _FakeScrollbackPort(manyLines),
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.normal,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    controller.onScrollNotification(syntheticVerticalScrollEnd(context));
    await tester.pumpAndSettle();

    expect(events, isEmpty);
  });

  testWidgets('detach 之后不调用 onViewportSettled', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    final key = await pumpScrollableAnsiTextView(tester, text: manyLines);
    final context = tester.element(find.byType(AnsiTextView));

    final events = <_SettledEvent>[];
    final controller = TerminalScrollFollowController(
      scrollback: _FakeScrollbackPort(manyLines),
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    controller.attach(ScrollController());
    controller.detach();
    controller.onScrollNotification(syntheticVerticalScrollEnd(context));
    await tester.pumpAndSettle();

    expect(events, isEmpty);
  });

  testWidgets('进入 select 模式且快照确定后立即被调用 1 次（loadHistoryForScroll）', (
    tester,
  ) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    final key = await pumpScrollableAnsiTextView(tester, text: manyLines);

    final events = <_SettledEvent>[];
    final scrollback = _FakeScrollbackPort(manyLines);
    final controller = TerminalScrollFollowController(
      scrollback: scrollback,
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    await controller.loadHistoryForScrollForTesting();
    // 生产环境里触发预约帧的不是 `host.markNeedsBuild()`，
    // 而是 `loadHistoryForScroll` 里 `scrollback.setDisplayedContent`
    // 更新了 `viewNotifier.value`（`terminal_screen_ports.dart:277-279`），
    // 订阅它的 `ValueListenableBuilder` 之类会请求重建，
    // 因此才预约了帧。这里 controller 是从 widget tree 外部
    // 直接调用的，没有那个重建请求，所以改为显式预约
    // （`AutomatedTestWidgetsFlutterBinding.pump` 只在 `hasScheduledFrame`
    // 为真时才执行 handleDrawFrame）。
    WidgetsBinding.instance.scheduleFrame();
    await tester.pumpAndSettle();

    expect(events, hasLength(1));
    expect(events.single.snapshotIdentity.generation, 1);
  });

  testWidgets('每次快照确定时 generation 都会增加', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    final key = await pumpScrollableAnsiTextView(tester, text: manyLines);

    final events = <_SettledEvent>[];
    final scrollback = _FakeScrollbackPort(manyLines);
    final controller = TerminalScrollFollowController(
      scrollback: scrollback,
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    await controller.loadHistoryForScrollForTesting();
    WidgetsBinding.instance.scheduleFrame();
    await tester.pumpAndSettle();
    await controller.loadHistoryForScrollForTesting();
    WidgetsBinding.instance.scheduleFrame();
    await tester.pumpAndSettle();

    expect(events, hasLength(2));
    expect(events[0].snapshotIdentity.generation, 1);
    expect(events[1].snapshotIdentity.generation, 2);
  });

  testWidgets('visibleLineRange 最初为 null、下一帧变为非 null 时只调用 1 次', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    // 尚未挂到 AnsiTextView 的 key（构造出 visibleLineRange()
    // 返回 null 的状态）。
    final key = GlobalKey<AnsiTextViewState>();

    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final events = <_SettledEvent>[];
    final controller = TerminalScrollFollowController(
      scrollback: _FakeScrollbackPort(manyLines),
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    // 第 1 次: key 未挂载，所以 visibleLineRange() 为 null。
    // 会注册下一帧的重试（含 scheduleFrame()）。
    controller.onScrollNotification(
      syntheticVerticalScrollEnd(capturedContext),
    );
    expect(events, isEmpty);

    // 下一帧把真实的 AnsiTextView 挂到同一个 key 上。
    await pumpScrollableAnsiTextView(tester, text: manyLines, key: key);

    expect(events, hasLength(1));
  });

  testWidgets('visibleLineRange 连续 2 次为 null 时通知 0 次且不再重试', (tester) async {
    final manyLines = List.generate(200, (i) => 'line $i').join('\n');
    // 一直不挂载的 key。
    final key = GlobalKey<AnsiTextViewState>();

    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final events = <_SettledEvent>[];
    final controller = TerminalScrollFollowController(
      scrollback: _FakeScrollbackPort(manyLines),
      viewport: TerminalViewportPort(key),
      nav: _FakeNavigationPort(),
      host: _FakeHost(),
      validator: _FakeValidator(),
      mode: () => TerminalMode.select,
    );
    controller.onViewportSettled =
        (snapshotIdentity, lineCount, visibleRange) => events.add((
          snapshotIdentity: snapshotIdentity,
          lineCount: lineCount,
          visibleRange: visibleRange,
        ));

    controller.onScrollNotification(
      syntheticVerticalScrollEnd(capturedContext),
    );
    expect(events, isEmpty);

    // 即使重试帧触发，key 仍保持未挂载
    // （visibleLineRange() 第 2 次仍为 null → 不再继续重试）。
    await tester.pump();
    await tester.pump();
    expect(events, isEmpty);
    // 即使 events 一直为空，
    // 对无限重试的实现也检测不出来，所以还要确认之后没有再预约
    // 任何帧（＝没有注册重试）。
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 再确认即使过了更长时间，也没有注册新的重试。
    await tester.pump(const Duration(seconds: 1));
    expect(events, isEmpty);
  });
}
