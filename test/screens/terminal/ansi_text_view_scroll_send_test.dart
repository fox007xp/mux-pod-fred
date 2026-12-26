import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/tmux/pane_navigator.dart';

import '../../helpers/fake_settings_notifier.dart';

class _FixedTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 800.0,
    calculatedFontSize: 14.0,
  );
}

// inventory: TERM-SCROLL-009
/// AnsiTextView 单体的 scrollSend 显示分支测试（C5、D5/M2/M5）。
///
/// 1 tick = `_lineHeight × 1.5` = (fontSize 10 × 1.2) × 1.5 = **18.0px**
/// （行高系数统一为 `FontCalculator.lineHeightRatio = 1.2`，见 main #79）。
/// 拖拽距离以 18.0px 为单位指定（把 fontSize 固定为 10，
/// 即可无浮点误差地精确算出整数倍 tick）。
const double _kTickPx = 18.0;

/// 可滚动的 200 行文本（用于验证列表偏移）。
String get _scrollableText => List.generate(200, (i) => 'line$i').join('\n');

Widget _buildSubject({
  required TerminalMode mode,
  required List<int> ticks,
  void Function(double scale)? onZoomChanged,
  void Function(SwipeDirection direction)? onTwoFingerSwipe,
}) {
  return ProviderScope(
    overrides: [
      settingsProvider.overrideWith(
        () => FakeSettingsNotifier(
          settings: const AppSettings(adjustMode: 'none', fontSize: 10.0),
        ),
      ),
      terminalDisplayProvider.overrideWith(
        () => _FixedTerminalDisplayNotifier(),
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: AnsiTextView(
          text: _scrollableText,
          paneWidth: 80,
          paneHeight: 24,
          mode: mode,
          onScrollSendTicks: (t) => ticks.add(t),
          onZoomChanged: onZoomChanged,
          onTwoFingerSwipe: onTwoFingerSwipe,
        ),
      ),
    ),
  );
}

Finder _verticalScrollable() => find.descendant(
  of: find.byType(AnsiTextView),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AnsiTextView scrollSend display branch (C5、D5)', () {
    testWidgets(
      'TERM-SCROLL-010 drag up emits positive ticks (1 tick = lineHeight * 1.5)',
      (tester) async {
        final ticks = <int>[];
        await tester.pumpWidget(
          _buildSubject(mode: TerminalMode.scrollSend, ticks: ticks),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(const Offset(200, 400));
        await gesture.moveBy(const Offset(0, -_kTickPx));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -_kTickPx));
        await tester.pump();
        await gesture.up();
        await tester.pump();

        // 向上拖拽 = 发送向上滚动（ticks > 0）
        expect(ticks, [1, 1]);
      },
    );

    testWidgets('TERM-SCROLL-011 drag down emits negative ticks', (
      tester,
    ) async {
      final ticks = <int>[];
      await tester.pumpWidget(
        _buildSubject(mode: TerminalMode.scrollSend, ticks: ticks),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(const Offset(200, 400));
      await gesture.moveBy(const Offset(0, _kTickPx * 2));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      // 向下拖拽 = 发送向下滚动（ticks < 0）。一次 Update 产生 2 个 tick。
      expect(ticks, [-2]);
    });

    testWidgets(
      'TERM-SCROLL-012 ±25% hysteresis dead-zone suppresses small reversals',
      (tester) async {
        final ticks = <int>[];
        await tester.pumpWidget(
          _buildSubject(mode: TerminalMode.scrollSend, ticks: ticks),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(const Offset(200, 400));
        // 上拖 3 个 tick（63px）→ [3]。之后 fraction 为 0。
        await gesture.moveBy(const Offset(0, -_kTickPx * 3));
        await tester.pump();
        expect(ticks, [3]);
        // 上拖 0.6 个 tick（12.6px）→ fraction 0.6（不触发）。
        await gesture.moveBy(const Offset(0, -_kTickPx * 0.6));
        await tester.pump();
        expect(ticks, [3]);
        // 下拖 0.2 个 tick（4.2px）→ 方向反转但未超过 ±25% 死区 → 忽略。
        await gesture.moveBy(const Offset(0, _kTickPx * 0.2));
        await tester.pump();
        expect(ticks, [3]);
        // 下拖 0.3 个 tick（6.3px）→ 反转成立（≥0.25）并重置零头 → fraction -0.3。
        await gesture.moveBy(const Offset(0, _kTickPx * 0.3));
        await tester.pump();
        expect(ticks, [3]);
        // 下拖 0.8 个 tick（16.8px）→ fraction -1.1 → 触发 -1。
        await gesture.moveBy(const Offset(0, _kTickPx * 0.8));
        await tester.pump();
        expect(ticks, [3, -1]);
        await gesture.up();
        await tester.pump();
      },
    );

    testWidgets(
      'TERM-SCROLL-013 scrollSend: SelectionArea absent and offset frozen',
      (tester) async {
        // scrollSend: 不选择文本（不放置 SelectionArea）。
        final ticks = <int>[];
        await tester.pumpWidget(
          _buildSubject(mode: TerminalMode.scrollSend, ticks: ticks),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SelectionArea), findsNothing);

        // ListView 的偏移因 NeverScrollableScrollPhysics 而不动。
        final scrollable = _verticalScrollable();
        final position = tester.state<ScrollableState>(scrollable).position;
        position.jumpTo(1000);
        await tester.pump();
        final before = position.pixels;

        final gesture = await tester.startGesture(const Offset(200, 400));
        await gesture.moveBy(const Offset(0, -_kTickPx * 3));
        await tester.pump();
        await gesture.moveBy(const Offset(0, _kTickPx * 2));
        await tester.pump();
        await gesture.up();
        await tester.pump();

        expect(position.pixels, before, reason: 'scrollSend 期间本地滚动无效（偏移不动）');
        expect(ticks, isNotEmpty, reason: '拖拽被转换为发送 tick 而不是滚动');
      },
    );

    testWidgets('select mode uses the app-owned selection, not SelectionArea '
        '(4 条路径分离、D12)', (tester) async {
      await tester.pumpWidget(
        _buildSubject(mode: TerminalMode.select, ticks: <int>[]),
      );
      await tester.pumpAndSettle();
      // Flutter 标准的 SelectionArea 在 ListView 内长按选字会因位置不同而
      // 失败，因此 select 模式使用应用自实现的选字手势。
      expect(find.byType(SelectionArea), findsNothing);
      expect(
        find.byKey(const ValueKey('terminal-select-gesture')),
        findsOneWidget,
      );
    });

    testWidgets('TERM-SCROLL-014 two-finger pan does not trigger pane swipe in '
        'scrollSend (M5)', (tester) async {
      final ticks = <int>[];
      SwipeDirection? swiped;
      await tester.pumpWidget(
        _buildSubject(
          mode: TerminalMode.scrollSend,
          ticks: ticks,
          onTwoFingerSwipe: (d) => swiped = d,
        ),
      );
      await tester.pumpAndSettle();

      final g1 = await tester.startGesture(const Offset(150, 400), pointer: 1);
      final g2 = await tester.startGesture(const Offset(250, 400), pointer: 2);
      await tester.pump();
      await g1.moveBy(const Offset(0, -120));
      await g2.moveBy(const Offset(0, -120));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pump();

      // 双指滑动（切换 pane）在 scrollSend 期间无效（M5）。
      expect(swiped, isNull);
      // 也不会误当作单指拖拽触发（scale recognizer 胜出）。
      expect(ticks, isEmpty);
    });

    testWidgets(
      'TERM-SCROLL-015 pinch zoom is inert in scrollSend (Phase 3 #6、B5 '
      '实测确认存在竞争)',
      (tester) async {
        final ticks = <int>[];
        final zoomScales = <double>[];
        await tester.pumpWidget(
          _buildSubject(
            mode: TerminalMode.scrollSend,
            ticks: ticks,
            onZoomChanged: (s) => zoomScales.add(s),
          ),
        );
        await tester.pumpAndSettle();

        final g1 = await tester.startGesture(
          const Offset(150, 400),
          pointer: 1,
        );
        final g2 = await tester.startGesture(
          const Offset(250, 400),
          pointer: 2,
        );
        await tester.pump();
        // 张开手指（捏合外扩 = 放大）。
        await g1.moveBy(const Offset(-40, 0));
        await g2.moveBy(const Offset(40, 0));
        await tester.pump();
        await g1.up();
        await g2.up();
        await tester.pump();

        // scrollSend 期间禁用 zoom 识别器（Phase 3 #6 分支、B5 实测:
        // 缩放识别器一旦加入 arena，单指拖拽的 Update 就会
        // 丢失导致发送 tick 不足。缩放请在退出该模式后再进行）。
        expect(zoomScales, isEmpty, reason: 'scrollSend 期间捏合缩放无效（Phase 3 #6）');
        // 捏合操作不会被误解释为发送 tick。
        expect(ticks, isEmpty);
      },
    );

    testWidgets('normal mode drag does not emit ticks (仅 scrollSend 分支)', (
      tester,
    ) async {
      final ticks = <int>[];
      await tester.pumpWidget(
        _buildSubject(mode: TerminalMode.normal, ticks: ticks),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(const Offset(200, 400));
      await gesture.moveBy(const Offset(0, -_kTickPx * 3));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(ticks, isEmpty, reason: 'normal 模式是原有的列表滚动（不发送 tick）');
    });
  });
}
