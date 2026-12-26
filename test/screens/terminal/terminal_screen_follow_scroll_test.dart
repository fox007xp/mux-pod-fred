import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_read.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';
import 'package:flutter_muxpod/widgets/scroll_to_bottom_button.dart';

import '../../helpers/terminal_test_scaffold.dart';

// G4 实测的 snapshot fixture（workspace label 为 lab-ws1 / pane 为 w1:p1）。
// 与其说是终端内容，不如说是画面前提，只用于 target 解析。
const kHerdrSnapshotFixture =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
    '"focused_workspace_id":"w1","layouts":[],'
    '"panes":[{"agent_status":"unknown","cwd":"/tmp","focused":true,'
    '"foreground_cwd":"/tmp","pane_id":"w1:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_6586edf6f766f1","workspace_id":"w1"}],"protocol":17,'
    '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
    '"pane_count":1,"tab_id":"w1:t1","workspace_id":"w1"}],'
    '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
    '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
    '"pane_count":1,"tab_count":1,"workspace_id":"w1"}]},'
    '"type":"session_snapshot"}}';

/// 用脚本控制轮询响应的 reader（沿用既有 epoch 测试）。
class _ScriptedHerdrPaneContentReader implements PaneContentReader {
  String pollContent = '';

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    if (request.purpose == PaneReadPurpose.scrollback) {
      return MultiplexerPaneSnapshot(content: pollContent);
    }
    return MultiplexerPaneSnapshot(content: pollContent);
  }
}

Connection _herdrConnection() {
  return Connection(
    id: 'test-conn',
    name: 'Herdr Server',
    host: 'testhost',
    port: 22,
    username: 'user',
    multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
    createdAt: DateTime(2025, 1, 1),
  );
}

/// 固定字体设置（fontSize 10、adjustMode none → lineHeight = 12px）。
const _kFixedFontSettings = AppSettings(
  keepScreenOn: false,
  adjustMode: 'none',
  fontSize: 10.0,
);

String _lines(int n) => List.generate(n, (i) => 'line $i').join('\n');

/// 横向超出视口的行（用于验证 axis 过滤）。
String _wideLines(int n) => List.generate(n, (i) => 'x' * 200).join('\n');

Finder _verticalTerminalScrollable() => find.descendant(
  of: find.byType(AnsiTextView),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  ),
);

ScrollPosition _scrollPosition(WidgetTester tester) =>
    tester.state<ScrollableState>(_verticalTerminalScrollable()).position;

bool _fabLocked(WidgetTester tester) => tester
    .widget<ScrollToBottomButton>(find.byType(ScrollToBottomButton))
    .locked;

/// 伴随内容伸缩的轮询（pump 超过自适应轮询上限 2000ms 的
/// 2500ms，保证至少触发 1 次轮询，与既有 epoch
/// 测试相同）。帧后回调（followToBottom）的执行部分用额外的
/// pump() 消化。
Future<void> _pumpPoll(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 2500));
  await tester.pump();
}

/// 消化 FAB 点击/长按的 `scrollToBottom()`（animateTo 300ms）。
///
/// `scrollToBottom()` 只注册 `addPostFrameCallback`，不会预约帧，
/// 所以测试侧要显式请求帧。另外 Ticker 会在
/// 第一帧设置 startTime、elapsed=0，所以用 2 次带 duration 的
/// pump 来反映经过的时间。
Future<void> _pumpScrollToBottom(WidgetTester tester) async {
  tester.binding.scheduleFrame();
  await tester.pump(); // postFrameCallback → animateTo 开始
  await tester.pump(const Duration(milliseconds: 100)); // 首次 tick（设置 startTime）
  await tester.pump(const Duration(milliseconds: 400)); // 消化经过的 300ms
}

/// 初始显示: 用 300 行内容让 ListView 可滚动，
/// 并消化首次 _scrollToCaret（延迟 100ms）→ 末尾对齐（animateTo 300ms）。
Future<void> _pumpTerminal(
  WidgetTester tester,
  _ScriptedHerdrPaneContentReader reader,
) async {
  await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: _herdrConnection(),
    sessionName: 'lab-ws1',
    initialPaneId: 'w1:p1',
    paneContentReader: reader,
    execOutputs: {'herdr api snapshot': kHerdrSnapshotFixture},
    settings: _kFixedFontSettings,
    settle: false,
  );
  // 消化首次 _scrollToCaret（延迟 100ms）→ 末尾对齐（animateTo 300ms）。
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 500));
}

/// 设置菜单 → 选择 Select Mode（实时轮询中不能用 pumpAndSettle，所以手动 pump）。
Future<void> _enterSelectMode(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.settings));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('Select / Copy Text'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('TerminalScreen follow-scroll (Issue #87 + FAB 锁定)', () {
    testWidgets('显示在底部时内容增长，下一次轮询后 offset == maxScrollExtent（自动跟随）', (
      tester,
    ) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      final position = _scrollPosition(tester);
      expect(
        position.maxScrollExtent,
        greaterThan(0),
        reason: '内容超出视口、处于可滚动状态',
      );
      expect(position.pixels, closeTo(position.maxScrollExtent, 1.0));

      // 内容从 300 行增长到 330 行 → 下一次轮询后跟随。
      reader.pollContent = _lines(330);
      await _pumpPoll(tester);

      final after = _scrollPosition(tester);
      expect(
        after.pixels,
        closeTo(after.maxScrollExtent, 1.0),
        reason: '显示在底部时跟随内容增长并到达 maxScrollExtent',
      );
    });

    testWidgets('从底部向上拖动后停止跟随（offset 不变）', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      // 手指向下拖动（向上滚动 = 往历史方向）离开底部。
      await tester.drag(_verticalTerminalScrollable(), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // 消化弹性滚动

      final dragged = _scrollPosition(tester);
      expect(
        dragged.pixels,
        lessThan(dragged.maxScrollExtent - 50),
        reason: '已通过拖动离开底部',
      );
      final draggedPixels = dragged.pixels;

      // 内容增长也不跟随（offset 不变）。
      reader.pollContent = _lines(360);
      await _pumpPoll(tester);

      final after = _scrollPosition(tester);
      expect(after.pixels, closeTo(draggedPixels, 1.0), reason: '不在底部时不跟随内容增长');
    });

    testWidgets('从上部点击 FAB 回到底部，之后跟随内容增长', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      // 离开底部后点击 FAB 回到最底部。
      await tester.drag(_verticalTerminalScrollable(), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(ScrollToBottomButton), findsOneWidget);
      await tester.tap(find.byType(ScrollToBottomButton));
      await _pumpScrollToBottom(tester);

      final position = _scrollPosition(tester);
      expect(position.pixels, closeTo(position.maxScrollExtent, 1.0));

      // 点击后跟随重新生效。
      reader.pollContent = _lines(380);
      await _pumpPoll(tester);
      final after = _scrollPosition(tester);
      expect(
        after.pixels,
        closeTo(after.maxScrollExtent, 1.0),
        reason: '点击 FAB 回到底部后跟随内容增长',
      );
    });

    testWidgets('长按 FAB 锁定 → 向上拖动解除锁定 → 内容增长也不跟随', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      // 离开底部后长按 FAB 锁定在最底部。
      await tester.drag(_verticalTerminalScrollable(), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isTrue, reason: '长按后 locked prop 变为 true');
      await tester.pump(const Duration(milliseconds: 400)); // 消化 scrollToBottom
      expect(
        _scrollPosition(tester).pixels,
        closeTo(_scrollPosition(tester).maxScrollExtent, 1.0),
        reason: '锁定时滚动到最底部',
      );

      // 向上拖动（历史方向）手动滚动 → 解除锁定。
      await tester.drag(_verticalTerminalScrollable(), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(_fabLocked(tester), isFalse, reason: '手动滚动会解除锁定');
      final draggedPixels = _scrollPosition(tester).pixels;

      // 解除锁定后内容增长也不跟随。
      reader.pollContent = _lines(400);
      await _pumpPoll(tester);
      expect(
        _scrollPosition(tester).pixels,
        closeTo(draggedPixels, 1.0),
        reason: '解除锁定后不跟随内容增长',
      );
    });

    testWidgets('锁定中点击 FAB 只解除锁定（滚动位置不变）', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isTrue);
      await tester.pump(const Duration(milliseconds: 400)); // 消化 scrollToBottom

      final before = _scrollPosition(tester).pixels;
      await tester.tap(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isFalse, reason: '锁定中点击后 locked 变回 false');
      expect(
        _scrollPosition(tester).pixels,
        closeTo(before, 1.0),
        reason: '锁定中点击不会改变滚动位置',
      );
    });

    testWidgets('锁定中切换到 select 模式会解除锁定', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isTrue);

      await _enterSelectMode(tester);
      expect(_fabLocked(tester), isFalse, reason: '模式切换（select）会解除锁定');
    });

    testWidgets('锁定中切换到 scrollSend 模式会解除锁定', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isTrue);
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byIcon(Icons.settings));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Scroll Send Mode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(_fabLocked(tester), isFalse, reason: '模式切换（scrollSend）会解除锁定');
    });

    testWidgets('横向拖动不会解除锁定（axis 过滤）', (tester) async {
      // 用横向溢出的行让 horizontal SingleChildScrollView 存在。
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _wideLines(300);
      await _pumpTerminal(tester, reader);

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(_fabLocked(tester), isTrue);
      await tester.pump(const Duration(milliseconds: 400));

      // 纯横向拖动: horizontal ScrollView 的通知（带 dragDetails）
      // 会冒泡到 NotificationListener，但被 axis 过滤忽略。
      await tester.drag(_verticalTerminalScrollable(), const Offset(-200, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(_fabLocked(tester), isTrue, reason: '横向滚动不算「用户自己滚动」，保持锁定');
    });

    testWidgets('点击 FAB 的动画期间内容增长，点击后的跟随也不会失效', (tester) async {
      final reader = _ScriptedHerdrPaneContentReader()
        ..pollContent = _lines(300);
      await _pumpTerminal(tester, reader);

      // 离开底部。
      await tester.drag(_verticalTerminalScrollable(), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // 点击 FAB → animateTo（300ms）开始。
      await tester.tap(find.byType(ScrollToBottomButton));
      tester.binding.scheduleFrame();
      await tester.pump(); // postFrameCallback → animateTo 开始

      // 动画完成前发送 Enter 键（轮询加速、50ms）→
      // 动画期间触发轮询、内容增长
      // （Issue #87 的「在底部按 Enter → 跟随到新行」场景）。
      reader.pollContent = _lines(340);
      await tester.tap(find.byIcon(Icons.keyboard_return));
      await tester.pump(const Duration(milliseconds: 100)); // 触发加速轮询
      await tester.pump(); // 执行 followToBottom（postFrame）
      await tester.pump(const Duration(milliseconds: 400)); // 消化剩余的 animateTo

      final position = _scrollPosition(tester);
      expect(
        position.pixels,
        closeTo(position.maxScrollExtent, 1.0),
        reason: '动画期间的内容增长也要跟随并到达底部',
      );

      // 点击带来的跟随此后仍然有效（中间通知没有把 pin 置为 false）。
      reader.pollContent = _lines(380);
      await _pumpPoll(tester);
      final after = _scrollPosition(tester);
      expect(
        after.pixels,
        closeTo(after.maxScrollExtent, 1.0),
        reason: '点击后的跟随没有因动画期间的竞争而丢失',
      );
    });
  });
}
