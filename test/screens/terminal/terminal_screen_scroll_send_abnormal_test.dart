import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/terminal_zoom.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

void main() {
  group('scrollSend P2: 異常系（R6/M4/H4②）', () {
    testWidgets('TERM-SCROLL-025 断开时丢弃合并的 tick 且不发送（R6）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');

      client.setConnected(SshConnectionState.disconnected);
      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 3);
      // 即使推进多次 100ms flush 也不会发送（已丢弃、不入队）。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(
        client.sendKeysCommands,
        isEmpty,
        reason: '断开时丢弃待发送 tick 且不发送（R6）',
      );
    });

    testWidgets(
      'TERM-SCROLL-026 检测到 copy-mode 切换到 select，且切换前合并的 tick 不发送（D2）',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          settings: kKeySendSettings,
        );
        await enterMode(tester, 'Scroll Send Mode');

        // 先把轮询间隔提升到最小（50ms），再持续输出 copy-mode。
        await tester.sendKeyEvent(LogicalKeyboardKey.pageUp); // _boostPolling
        await tester.pump();
        client.sendKeysCommands.clear();
        client.execOutputs['capture-pane'] =
            'copy body\n11,12,100,40\ncopy-mode';

        // 为确保检测轮询（≤50ms 后）比 flush（100ms 后）先执行，
        // 小步 pump 直到能确认已检测到 copy-mode。
        await dragUpTicks(tester, 2);
        for (var i = 0; i < 6 && mode(tester) != TerminalMode.select; i++) {
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(
          mode(tester),
          TerminalMode.select,
          reason: 'scrollSend 中检测到 copy-mode 自动切换到 select（tmux，L0-a #7）',
        );

        // 切换后再推进 flush，切换前积累的 tick 也不会发送。
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump();
        expect(
          client.sendKeysCommands.any((c) => c.contains(r'\x1b[5~')),
          isFalse,
          reason: '检测到 copy-mode 后合并缓冲区被清空，不发送（D2）',
        );
        // 最小审计（A8）：记录了 copy-mode 自动切换事件。
        final dynamic state = stateOf(tester);
        final events = (state.herdrSwitchEventsForTesting() as List)
            .cast<String>();
        expect(
          events.any((e) => e.contains('copy-mode auto transition')),
          isTrue,
          reason: 'C12：copy-mode 自动切换已写入环形日志缓冲区',
        );
      },
    );

    testWidgets('TERM-SCROLL-027 切换模式时取消合并定时器并丢弃保留 tick（M4）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');

      client.sendKeysCommands.clear();
      await dragUpTicks(tester, 3); // 累积（启动 100ms 定时器）

      // 在 100ms 的 flush 触发前，通过 indicator 的关闭按钮切回 Normal
      // （C11：`_exitToNormalMode` → `_discardPendingScrollTicks`，M4）。
      // 点击不会推进测试时间，因此保证先于 flush 执行
      // （pumpAndSettle 内部会推进 100ms，因此不使用）。
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(mode(tester), TerminalMode.normal);

      // 验证定时器已取消且保留 tick 已丢弃：即使充分推进 flush 周期，
      // 也不会有任何发送。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(client.sendKeysCommands, isEmpty, reason: '切换模式时保留的 tick 被丢弃（M4）');
    });

    // inventory: TEST-SCROLL-FIT-ZOOM-001
    testWidgets('scrollSend 自适应缩放：进入时缩小，退出时恢复', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kFitZoomSettings,
      );
      expect(currentZoom(tester), kMaxZoomFactor);

      // 进入 scrollSend → 缩小到终端整体可放入屏幕的缩放比例。
      await enterMode(tester, 'Scroll Send Mode');
      final fitZoom = currentZoom(tester);
      expect(
        fitZoom,
        lessThan(kMaxZoomFactor),
        reason: '缩放为 5.0 时终端超出屏幕，因此应缩小',
      );
      expect(mode(tester), TerminalMode.scrollSend);

      // 切回 normal → 恢复原来的缩放倍率。
      await enterMode(tester, 'Normal Mode');
      expect(mode(tester), TerminalMode.normal);
      expect(
        currentZoom(tester),
        kMaxZoomFactor,
        reason: '退出 scrollSend 后恢复为应用前的缩放',
      );
    });

    // inventory: TEST-SCROLL-FIT-ZOOM-002
    testWidgets('autoFitZoomOnScrollSend 关闭时不改变缩放', (tester) async {
      const offSettings = AppSettings(
        keepScreenOn: false,
        adjustMode: 'none',
        fontSize: 10.0,
        zoomFactor: kMaxZoomFactor,
        autoFitZoomOnScrollSend: false,
      );
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: offSettings,
      );
      expect(currentZoom(tester), kMaxZoomFactor);

      await enterMode(tester, 'Scroll Send Mode');
      expect(mode(tester), TerminalMode.scrollSend);
      expect(
        currentZoom(tester),
        kMaxZoomFactor,
        reason: '设置关闭时不改变 zoomFactor',
      );
    });
  });
}
