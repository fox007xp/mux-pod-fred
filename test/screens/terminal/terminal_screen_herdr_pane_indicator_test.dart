import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr pane indicator (Phase 3)', () {
    // pane indicator 用的 pump 辅助函数: 至少提供 1 个 snapshot（带 layout）。
    // 传入 [snapshotQueue] 时，[`_fetchHerdrSessions`] 的强制重新获取会依次消费
    // （连接时 resolve → setup indicator fetch（cache 命中）→ 每次强制重新获取）。
    Future<void> pumpHerdrForIndicator(
      WidgetTester tester, {
      required String snapshotFixture,
      List<String>? snapshotQueue,
    }) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': snapshotFixture,
          'herdr pane read': 'content\n',
        },
        execOutputQueues: snapshotQueue == null
            ? const {}
            : {'herdr api snapshot': snapshotQueue},
        settle: false,
      );
      // 推进连接时 resolve + setup 的 indicator 设置 + 首次轮询。
      await tester.pump(const Duration(milliseconds: 100));
    }

    // 取 1 个正在绘制的 _PaneLayoutPainter（widget 树里的 CustomPaint）。
    CustomPainter panePainterOf(WidgetTester tester) =>
        tester.widget<CustomPaint>(paneIndicatorPainter().first).painter!;

    // 让 painter 绘制，返回所有 drawRect 的矩形（用于验证 #18 归一化）。
    List<Rect> paintedRects(CustomPainter painter, Size size) {
      final canvas = TestRecordingCanvas();
      painter.paint(canvas, size);
      return canvas.invocations
          .where((inv) => inv.invocation.memberName == #drawRect)
          .map((inv) => inv.invocation.positionalArguments.first as Rect)
          .toList();
    }

    testWidgets('#8: herdr 连接 + 2 pane layout 下显示 pane indicator', (
      tester,
    ) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrTwoPaneLayoutSnapshotFixture,
      );
      expect(paneIndicatorPainter(), findsWidgets);
      // painter 的输入是 2 个 pane（w1:p1 / w1:p2）。
      final painter = panePainterOf(tester);
      final panes = List<MultiplexerPane>.from((painter as dynamic).panes);
      expect(panes, hasLength(2));
      expect(panes.map((p) => p.id).toSet(), {'w1:p1', 'w1:p2'});

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#9: 点击 indicator 打开 herdr 用的 pane 选择器（Select Pane）', (
      tester,
    ) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrTwoPaneLayoutSnapshotFixture,
      );

      // 点击 indicator → _showHerdrPaneSelector（herdr 专有、HIGH-4）
      await tester.tap(paneIndicatorPainter());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 用 herdr 专有元素判定: Select Pane 标题 + MultiplexerPaneTile key。
      // （粒度上不会误认成 tmux 用的 _showPaneSelector）
      expect(find.text('Select Pane'), findsOneWidget);
      expect(find.byKey(const ValueKey('mux-sel-pane-w1:p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('mux-sel-pane-w1:p2')), findsOneWidget);
      // A10: pane 显示名优先用 cwd（/a、/b）。
      expect(find.text('/a'), findsOneWidget);
      expect(find.text('/b'), findsOneWidget);

      // 关闭面板并消化 pending 定时器。
      await tester.tapAt(const Offset(500, 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#10: 单 pane 时不显示 indicator（panes<=1 守卫）', (tester) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrLargeLayoutSnapshotFixture,
      );
      expect(paneIndicatorPainter(), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#11: zoom 中也绘制非 zoom 底层的 2 pane 分割', (tester) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrZoomedTwoPaneSnapshotFixture,
      );
      expect(paneIndicatorPainter(), findsWidgets);
      // 不做 zoom 特殊处理: 绘制底层（非 zoom rect）的 2 个 pane。
      final painter = panePainterOf(tester);
      final panes = List<MultiplexerPane>.from((painter as dynamic).panes);
      expect(panes, hasLength(2));
      expect(panes[0].width, 100, reason: '必须使用非 zoom 底层的 rect');

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#12: mutation 后同步时同一 id 的 rect 变化（resize）会重绘', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        execOutputQueues: {
          // 连接时 resolve（force）: 2 pane → mutation 后同步（force）: resize 版
          'herdr api snapshot': [
            kHerdrTwoPaneLayoutSnapshotFixture,
            kHerdrIndicatorResizeSnapshotFixture,
          ],
        },
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      final painterBefore = panePainterOf(tester);
      final panesBefore = List<MultiplexerPane>.from(
        (painterBefore as dynamic).panes,
      );
      expect(panesBefore.first.width, 100);

      // mutation 后同步（H5/T18 单一路径）: 强制重新获取 → 同一 pane 重新解析（无 switch）
      final dynamic state = tester.state(find.byType(TerminalScreen));
      await state.syncAfterHerdrMutationForTesting(
        eventLabel: 'test mutation sync',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // indicator 的 panes 更新为新布局（同一 id、rect 变化）。
      final painterAfter = panePainterOf(tester);
      final panesAfter = List<MultiplexerPane>.from(
        (painterAfter as dynamic).panes,
      );
      expect(panesAfter, hasLength(2));
      expect(panesAfter.first.id, 'w1:p1');
      expect(
        panesAfter.first.width,
        130,
        reason: '即使 id 相同，rect 变化（resize）也要反映到 indicator',
      );
      // shouldRepaint: MultiplexerPane.== 只比较 id，但显式比较 rect 后为 true。
      expect(
        (painterAfter as dynamic).shouldRepaint(painterBefore),
        isTrue,
        reason: '只有同一 id 的 rect 变化时 shouldRepaint 也要为 true（B-2）',
      );
      // 强制重新获取确实通过 CLI 发出（连接时 1 次 + mutation 后 1 次）。
      expect(
        client.execCommands
            .where((c) => c.contains('herdr api snapshot'))
            .length,
        greaterThanOrEqualTo(2),
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#12b: mutation 后同步时新增 pane（2→3）反映到 indicator', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrTwoPaneLayoutSnapshotFixture,
            kHerdrThreePaneLayoutSnapshotFixture,
          ],
        },
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      final panesBefore = List<MultiplexerPane>.from(
        (panePainterOf(tester) as dynamic).panes,
      );
      expect(panesBefore, hasLength(2));

      final dynamic state = tester.state(find.byType(TerminalScreen));
      await state.syncAfterHerdrMutationForTesting(
        eventLabel: 'test split sync',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final panesAfter = List<MultiplexerPane>.from(
        (panePainterOf(tester) as dynamic).panes,
      );
      expect(
        panesAfter,
        hasLength(3),
        reason: 'mutation（split）成功后的新布局要反映到 indicator',
      );
      expect(panesAfter.map((p) => p.id).toSet(), {'w1:p1', 'w1:p2', 'w1:p3'});

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#13: 重连后同一 pane 重新解析（无 switch）时 indicator 也会更新', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrTwoPaneLayoutSnapshotFixture, // 连接时 resolve
            kHerdrIndicatorResizeSnapshotFixture, // 重连后重新解析
          ],
        },
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      final panesBefore = List<MultiplexerPane>.from(
        (panePainterOf(tester) as dynamic).panes,
      );
      expect(panesBefore.first.width, 100);

      // 重连成功（重新解析到同一 pane → 不提交切换的提前 return 路径）。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      final notifier = container.read(sshProvider.notifier) as FakeSshNotifier;
      notifier.onReconnectSuccess?.call();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      // 重连期间 notifier 会被清成 null，但在重新解析（提前 return 路径）的
      // 公共末尾会重新设置，新布局得以反映。
      expect(paneIndicatorPainter(), findsWidgets);
      final panesAfter = List<MultiplexerPane>.from(
        (panePainterOf(tester) as dynamic).panes,
      );
      expect(
        panesAfter.first.width,
        130,
        reason: '同一 pane 重新解析（无 switch）时 indicator 也要更新',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#14: 无 layout（全部 pane rect 为 0）时不显示 indicator（无空盒子）', (
      tester,
    ) async {
      // kHerdrSnapshotFixture: 无 layout → 全部 pane rect 为 0。
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrSnapshotFixture,
      );
      expect(
        paneIndicatorPainter(),
        findsNothing,
        reason: '全部 pane rect 为 0 时不显示空的半透明盒子（HIGH-2）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#18: 非 0 起点 rect（x:26/y:1）也会归一化为 0 起点后绘制', (tester) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrMinNormalizeSnapshotFixture,
      );
      expect(paneIndicatorPainter(), findsWidgets);

      final painter = panePainterOf(tester);
      // 输入保持非 0 起点（归一化在 paint 内、减去 min 归到 0）。
      final panes = List<MultiplexerPane>.from((painter as dynamic).panes);
      expect(panes, hasLength(2));
      expect(panes.first.left, 26);

      // 绘制矩形验证: 第一个 pane 的 left/top 归 0 起点，所有矩形都在区域内。
      final rects = paintedRects(painter, const Size(44, 44));
      expect(rects, isNotEmpty);
      expect(rects.first.left, 0, reason: '减去 min（x:26）后以 0 起点绘制（不归一化会偏移 26）');
      expect(rects.first.top, 0, reason: '减去 min（y:1）后以 0 起点绘制');
      for (final r in rects) {
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(44));
        expect(r.bottom, lessThanOrEqualTo(44));
      }

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#17: 用选择器切到另一个 pane 后 indicator 更新为切换后的状态', (tester) async {
      await pumpHerdrForIndicator(
        tester,
        snapshotFixture: kHerdrTwoPaneLayoutSnapshotFixture,
      );

      // 初始: activePaneId = w1:p1
      var painter = panePainterOf(tester);
      expect((painter as dynamic).activePaneId, 'w1:p1');

      // 打开 pane 选择器并选择 w1:p2（_herdrSelectPane → _switchHerdrTarget →
      // setter 在 switch 之后被调用、验证 CRITICAL-1 的顺序）。
      await tester.tap(paneIndicatorPainter());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Pane'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('mux-sel-pane-w1:p2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // switch 之后的注入会让 activePaneId 更新（旧值残留 = stale）。
      painter = panePainterOf(tester);
      expect(
        (painter as dynamic).activePaneId,
        'w1:p2',
        reason: '选择器切换（switch 后 setter）时 indicator 要更新',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('#19: 连接初期尚未取得 layout 时，poll 驱动的 snapshot 重新获取后显示 indicator', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        // 用 fake time（tester.pump 推进的 clock）驱动 TTL，在测试内复现 poll 路径的
        // snapshot 重新获取（连接 5s 之后）。
        herdrCacheClock: () => tester.binding.clock.now(),
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        execOutputQueues: {
          // 连接时 resolve（fetch#1）+ 之后的 cache 重新获取按 FIFO 消费。
          'herdr api snapshot': [
            kHerdrTwoPaneNoLayoutSnapshotFixture, // 连接初期: 尚未取得 layout
            kHerdrTwoPaneLayoutSnapshotFixture, // poll 驱动重新获取后: 有 layout
          ],
        },
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 连接初期无 layout（全部 rect 为 0）→ 因 HIGH-2 守卫不显示。
      expect(
        paneIndicatorPainter(),
        findsNothing,
        reason: '连接初期（未取得 layout）因 rect 为 0 而不显示',
      );

      // 推进时间直到超过 cache TTL(5s)，触发 poll 驱动的 snapshot 重新获取，
      // 让带 layout 的 snapshot 进入缓存（既有 poll 路径的定期重新获取）。
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();

      // 前提验证: poll 路径的 cache 重新获取确实取到了第 2 个 snapshot。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      final sshNotifier =
          container.read(sshProvider.notifier) as FakeSshNotifier;
      final client = sshNotifier.client as FakeSshClient;
      final snapshotExecs = client.execCommands
          .where((c) => c.contains('herdr api snapshot'))
          .length;
      expect(
        snapshotExecs,
        greaterThanOrEqualTo(2),
        reason: 'poll 驱动下已取得第 2 个 snapshot（带 layout）',
      );

      // 重新获取后的 snapshot 带有 layout，因此 indicator 应当显示。
      // （现行代码在 poll 路径上不重新设置 notifier，预期为 RED、#19）
      expect(
        paneIndicatorPainter(),
        findsWidgets,
        reason: '收到带 layout 的 snapshot 后 indicator 要显示',
      );
      final painter = panePainterOf(tester);
      final panes = List<MultiplexerPane>.from((painter as dynamic).panes);
      expect(panes, hasLength(2));
      expect(panes.first.width, 100, reason: 'layout 的 rect 要被反映');

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
