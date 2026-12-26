import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import 'package:flutter_muxpod/services/herdr/herdr_models.dart'
    show HerdrStatus;
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show
        HerdrScrollbackLinkHelperRunner,
        ScrollbackLinksResult,
        ScrollbackLinkRestore,
        ScrollbackLinkWindow;
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';
import 'helpers/scroll_send_test_helpers.dart' show enterMode, mode;
import 'helpers/herdr_experimental_settings.dart';

/// [HerdrScrollbackLinkHelperRunner] 的 fake。记录调用参数
/// （pane/cols/offsets）记录下来。而滚动窗口（与正文行对应关系）是否成功
/// 不属于本测试验证目标，返回窗口的链接固定为空
/// （widget 测试只断言「fake runner 收到的参数」和
/// 以及「bodyLinesFor 传入了非空的实际正文」两点）。
class _FakeScrollbackLinkRunner implements HerdrScrollbackLinkHelperRunner {
  int calls = 0;
  String? lastPaneId;
  int? lastCols;
  List<int>? lastOffsetsFromBottom;

  @override
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  }) async {
    calls++;
    lastPaneId = paneId;
    lastCols = cols;
    lastOffsetsFromBottom = offsetsFromBottom;
    return ScrollbackLinksResult(
      windows: [
        for (final offset in offsetsFromBottom)
          ScrollbackLinkWindow(
            requestedOffset: offset,
            actualOffset: offset,
            hyperlinks: PaneHyperlinks(frameWidth: cols, frameHeight: 0),
          ),
      ],
      restore: ScrollbackLinkRestore.exact,
    );
  }
}

void main() {
  group('TerminalScreen herdr caret (Phase 4)', () {
    group('herdr 滚动模式的链接读取', () {
      testWidgets('select 模式下确认滚动后 fake runner 会'
          '带 pane/cols/offsets 调用，bodyLinesFor 传入实际正文', (tester) async {
        final runner = _FakeScrollbackLinkRunner();
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
            'herdr pane read': 'hello\n',
          },
          herdrScrollbackLinkHelperRunner: runner,
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        await enterMode(tester, 'Select / Copy Text');
        expect(mode(tester), TerminalMode.select);
        // AnsiTextView 在 select 模式内容（herdr pane read 结果）
        // 等待重绘完成并计算好 _lastBodyLineTexts。
        await tester.pump(const Duration(milliseconds: 500));

        final dynamic state = tester.state(find.byType(TerminalScreen));
        final List<String> bodyLines = state
            .scrollbackLinkBodyLinesForTesting();
        expect(
          bodyLines,
          isNotEmpty,
          reason: '不是 bodyLinesFor 返回空数组也能通过的假阳性 GREEN',
        );
        expect(
          bodyLines.any((line) => line.contains('hello')),
          isTrue,
          reason: 'bodyLinesFor 传入的是当前显示的实际正文（"hello"）',
        );

        final context = tester.element(find.byType(AnsiTextView));
        state.notifyViewportSettledForTesting(context);
        // 推进时间超过 400ms 停止等待，触发一次往返请求。
        await tester.pump(const Duration(milliseconds: 500));

        // 因为进入 select 模式本身也会自动触发 1 次往返（
        // loadHistoryForScroll），确认它至少已被调用 1 次
        // （不要求严格等于 1 次，只校验往返请求的内容与参数）。
        expect(runner.calls, greaterThanOrEqualTo(1), reason: '停止等待后确实发生了往返请求');
        expect(
          runner.lastPaneId,
          'w1:p1',
          reason: 'currentScrollbackLinkPane() 传入了当前 pane id',
        );
        expect(
          runner.lastCols,
          80,
          reason:
              'currentScrollbackLinkPane() 传入了 layout rect 的宽度'
              '（kHerdrSnapshotWithLayoutFixture 的 w1:p1 rect 宽度）',
        );
        expect(runner.lastOffsetsFromBottom, isNotNull);
        expect(
          runner.lastOffsetsFromBottom!,
          isNotEmpty,
          reason: '窗口范围（offsetsFromBottom）已计算并传给 runner',
        );
      });

      testWidgets('退出 select 模式后待执行的往返被 cancelPending 抑制', (tester) async {
        final runner = _FakeScrollbackLinkRunner();
        // 第 2 次也请求与第 1 次相同的窗口
        // 会被 `ScrollbackLinkCache.hasFetched` 拦截，endSession 的
        // 无论是否接线往返都是 0 次从而无法区分。因此需要更多行数
        // 准备窗口数据，用 [jumpToLineFromTopForTesting] 改变实际滚动位置
        // 改变滚动位置，确保第 2 次请求的是尚未获取的窗口。
        //
        // 进一步验证 [HerdrScrollbackLinkReader] 的开始间隔 2 秒
        // （`minInterval`）间隔门控按真实时钟判断（需注入 `herdrCacheClock`
        // 除非显式传入时钟）。`tester.pump` 只能推进虚拟时钟，因此
        // 注入假时钟并推进与 pump 相同的时间幅度。
        var fakeNow = DateTime(2025, 1, 1);
        final lines = List.generate(500, (i) => 'line$i').join('\n');
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
            'herdr pane read': '$lines\n',
          },
          herdrScrollbackLinkHelperRunner: runner,
          herdrCacheClock: () => fakeNow,
          settle: false,
        );

        Future<void> pumpVirtual(Duration d) async {
          fakeNow = fakeNow.add(d);
          await tester.pump(d);
        }

        await pumpVirtual(const Duration(milliseconds: 100));

        await enterMode(tester, 'Select / Copy Text');
        expect(mode(tester), TerminalMode.select);
        // 进入 select 模式时自动触发的往返（loadHistoryForScroll）
        // 等动画/异步完成后再读取基准尺寸。
        await pumpVirtual(const Duration(milliseconds: 500));
        final callsAfterEntry = runner.calls;

        final dynamic state = tester.state(find.byType(TerminalScreen));
        // 把实际滚动位置移到中间某行，使第 2 次请求与第 1 次不同（未获取过的）
        // 发起窗口请求。
        state.jumpToLineFromTopForTesting(250);
        await pumpVirtual(const Duration(milliseconds: 1));
        final context = tester.element(find.byType(AnsiTextView));
        state.notifyViewportSettledForTesting(context);

        // 在停止等待 400ms 届满前（即往返尚未开始）执行 select
        // 退出当前模式。TerminalModeController.onModeChanged →
        // root 层的接线（切换到非 select 模式）→
        // 经由 HerdrScrollbackLinkReader.endSession（含 cancelPending）路径。
        // 模式变更（applyNormal）在点击回调内同步发生，因此
        // 确保在 400ms debounce 定时器触发前被取消。
        await pumpVirtual(const Duration(milliseconds: 100));
        await enterMode(tester, 'Normal Mode');
        expect(mode(tester), TerminalMode.normal);

        // 即使推进时间同时超过 400ms 停止等待和 2 秒开始间隔，
        // 已 cancelPending 的待执行项不会作为往返请求执行。
        await pumpVirtual(const Duration(milliseconds: 2600));

        expect(
          runner.calls,
          callsAfterEntry,
          reason:
              '退出 select 模式后，退出前调度的待执行获取'
              '被 cancelPending 抑制后，开始间隔 2 秒、停止等待 400ms'
              '即使超时，也不会对未获取窗口产生额外往返'
              '（endSession/cancelPending 的接线）',
        );
      });

      testWidgets('切到后台（AppLifecycleState.paused）时待执行往返'
          '被 cancelPending 抑制（onPausePolling 接线）', (tester) async {
        final runner = _FakeScrollbackLinkRunner();
        // 第 2 次请求与第 1 次往返相同的窗口
        // 会被 `ScrollbackLinkCache.hasFetched` 拦截，无论是否接线
        // 无论是否接线往返都是 0 次无法区分。因此准备更多行数
        // （超过一屏行数）的数据，用 [jumpToLineFromTopForTesting]
        // 来改变实际滚动位置，确保第 2 次请求未获取过的窗口
        // 让它发出请求。
        //
        // 进一步验证 [HerdrScrollbackLinkReader] 的开始间隔 2 秒
        // （`minInterval`）间隔门控使用真实时间（`DateTime.now()`）判断
        // 除非显式传时钟参数）。`tester.pump` 推进的只是定时器用的
        // 因为只推进虚拟时钟真实时间不变，测试中第一次之后紧接着
        // 要触发第 2 次往返，需通过 `herdrCacheClock` 注入伪时钟，
        // 需要推进与 pump 相同的时间幅度（不注入假时钟则无论是否接线
        // 无论是否接线第 2 次往返都不会发生，测试就失去了区分能力）。
        var fakeNow = DateTime(2025, 1, 1);
        final lines = List.generate(500, (i) => 'line$i').join('\n');
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
            'herdr pane read': '$lines\n',
          },
          herdrScrollbackLinkHelperRunner: runner,
          herdrCacheClock: () => fakeNow,
          settle: false,
        );

        Future<void> pumpVirtual(Duration d) async {
          fakeNow = fakeNow.add(d);
          await tester.pump(d);
        }

        await pumpVirtual(const Duration(milliseconds: 100));

        await enterMode(tester, 'Select / Copy Text');
        expect(mode(tester), TerminalMode.select);
        // 进入 select 模式时自动触发的往返（loadHistoryForScroll）
        // 等动画/异步完成后再读取基准尺寸。
        await pumpVirtual(const Duration(milliseconds: 500));
        final callsAfterEntry = runner.calls;

        final dynamic state = tester.state(find.byType(TerminalScreen));
        // 把实际滚动位置移到中间某行，使第 2 次请求与第 1 次不同（未获取过的）
        // 发起窗口请求。
        state.jumpToLineFromTopForTesting(250);
        await pumpVirtual(const Duration(milliseconds: 1));
        final context = tester.element(find.byType(AnsiTextView));
        state.notifyViewportSettledForTesting(context);

        // 在停止等待 400ms 届满前（即往返尚未开始）切后台
        // 进入前台。调用 _TerminalScreenState.didChangeAppLifecycle
        // State（terminal_screen.dart）的 AppLifecycleState.paused 分支 →
        // SessionLifecycle.pausePolling()（session_lifecycle.dart）的开头 →
        // env.onPausePolling → HerdrScrollbackLinkReader.cancelPending。
        // didChangeAppLifecycleState 的调用是同步的，因此 400ms
        // 确保在 debounce 定时器触发前被取消。
        await pumpVirtual(const Duration(milliseconds: 100));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await pumpVirtual(Duration.zero);

        // pausePolling 作用于 isActive（
        // 仅将 `runtime.isInBackground` 从 false 变为 true 也足以
        // HerdrScrollbackLinkReader._scheduleOrRunFetch 的后台跳过逻辑
        // 使往返次数变为 0。即使没有 cancelPending 接线也会出现，
        // 也会成立，导致分不清接线是否生效。因此在 400ms 届满前
        // 恢复为 resumed 并使 isActive 回到 true 后推进等待时间
        // 使结果差异只取决于 cancelPending（接线）是否存在。
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await pumpVirtual(Duration.zero);

        // 即使推进时间同时超过 400ms 停止等待和 2 秒开始间隔，
        // 已 cancelPending 的待执行项不会作为往返请求执行。
        await pumpVirtual(const Duration(milliseconds: 2600));

        expect(
          runner.calls,
          callsAfterEntry,
          reason:
              '切后台前一刻调度的待执行获取'
              '被 cancelPending 抑制后，resumed 恢复时 isActive 变为 true'
              '返回后，即使超过开始间隔 2 秒和停止等待 400ms，也不会向未获取窗口'
              '不产生额外往返（onPausePolling 接线）',
        );
      });

      testWidgets('断开操作（确认 Disconnect）时待执行往返被 cancelPending'
          '被抑制（onDisconnect 接线）', (tester) async {
        final runner = _FakeScrollbackLinkRunner();
        // 当第 2 次也请求与第 1 次相同的窗口时
        // 被 `ScrollbackLinkCache.hasFetched` 拦截，无论接线是否存在
        // 往返次数也是 0 就无法区分。因此准备较多行数的内容，
        // 通过 [jumpToLineFromTopForTesting] 改变实际滚动位置，
        // 确保第 2 次请求尚未获取的窗口。
        //
        // 另外 [HerdrScrollbackLinkReader] 的开始间隔 2 秒（`minInterval`）
        // 门控时间按真实时间（`DateTime.now()`）判定（不传 clock
        // 除非显式打开）。这里点击断开确认框的 Close 按钮后，验证画面
        // 因为仅有被 dispose 前的短暂真实时间余量（见下文），
        // 通过预先将 `herdrCacheClock` 的假时钟大幅推进，
        // 通过真实 pump 推进 400ms 停止等待即可同时满足开始间隔门控。
        var fakeNow = DateTime(2025, 1, 1);
        final lines = List.generate(500, (i) => 'line$i').join('\n');
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
            'herdr pane read': '$lines\n',
          },
          herdrScrollbackLinkHelperRunner: runner,
          herdrCacheClock: () => fakeNow,
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        await enterMode(tester, 'Select / Copy Text');
        expect(mode(tester), TerminalMode.select);
        await tester.pump(const Duration(milliseconds: 500));
        final callsAfterEntry = runner.calls;

        final dynamic state = tester.state(find.byType(TerminalScreen));
        // 把实际滚动位置移到中间某行，使第 2 次请求与第 1 次不同（未获取过的）
        // 发起窗口请求。
        state.jumpToLineFromTopForTesting(250);
        await tester.pump();

        // 设置菜单 →「Disconnect」→ 打开确认弹窗这一段流程
        // 预先完成这些异步操作（避免菜单/弹窗开关动画
        // 消耗掉这段时间差，让 400ms 停止等待计时从头开始）。
        await tester.tap(find.byIcon(Icons.settings));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Disconnect'));
        await tester.pumpAndSettle();

        // 从这里开始计时 400ms 的停止等待。
        final context = tester.element(find.byType(AnsiTextView));
        state.notifyViewportSettledForTesting(context);
        // 在不推进 pump 虚拟时间的前提下跨过 2 秒开始间隔门控
        // （后续仅靠 420ms 的 pump 即可让 400ms 停止等待 debounce 定时器
        // 同时满足两者）。
        fakeNow = fakeNow.add(const Duration(seconds: 3));

        // 点击确认弹窗的「Close」按钮。随后 disconnect()
        // （session_connection.dart）开头的 env.onDisconnect?.call() 即使
        // 同步执行（随后的 SSH 断开与 Navigator.pop 是异步的）。
        await tester.tap(find.text('Close'));
        await tester.pump();

        // 若在此处直接 pumpAndSettle 或使用较大的
        // 若用固定 duration 推进，Navigator.pop 引起的页面转场动画
        // 操作完成返回导致 TerminalScreen 自身被 dispose
        // （disposeCaches() → scrollbackLinkReader.dispose() 这条
        // 说明即便不走 onDisconnect 接线保留项也会清除），因此
        // 验证「不发生往返」是由 dispose 导致而非接线缺失
        // 区分不开。实测（由探针测试确认）从这一刻起
        // 420ms 的 pump 后画面尚未 dispose，而 500ms 的 pump
        // 就会被 dispose。420ms 已超过 400ms 停止等待时间，因此
        // 在页面仍存活（非 dispose 路径）的情况下验证 cancelPending
        // 测试结果完全由接线与否决定，能够有效区分两者。
        await tester.pump(const Duration(milliseconds: 420));

        expect(
          find.byType(TerminalScreen).evaluate().isNotEmpty,
          isTrue,
          reason:
              '此时 TerminalScreen 尚未 dispose'
              '（不是通过 dispose 触发的 disposeCaches，而是验证 onDisconnect 的接线'
              '用于验证的前提）',
        );

        expect(
          runner.calls,
          callsAfterEntry,
          reason:
              '断开操作前一刻调度的待执行获取被 cancelPending'
              '被抑制，即使超过开始间隔 2 秒和停止等待 400ms，也不会向未获取的'
              '不会向窗口发起额外往返（onDisconnect 接线）',
        );
      });
    });
  });
}
