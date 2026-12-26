import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr AutoFit (bug1)', () {
    testWidgets('从 layout 的 pane rect 解析出 paneWidth 并用于 AutoFit', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrLargeLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        settle: false,
      );

      // 轮询解析出 snapshot cache 里的 layout rect（120x24），
      // _viewNotifier 的 paneWidth / paneHeight 随之更新。
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      final terminal = tester.widget<AnsiTextView>(find.byType(AnsiTextView));
      expect(
        terminal.paneWidth,
        120,
        reason: '应从 herdr 快照 layout rect 解析出 paneWidth',
      );
      expect(
        terminal.paneHeight,
        24,
        reason: '应从 herdr 快照 layout rect 解析出 paneHeight',
      );
    });

    testWidgets('缩放中 AutoFit 按 layout.area（整页区域）而非 pane rect 宽度计算', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotZoomedFixture,
          'herdr pane read': 'content\n',
        },
        settle: false,
      );

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      final terminal = tester.widget<AnsiTextView>(find.byType(AnsiTextView));
      // pane rect 是非缩放尺寸（宽 40），但显示区域按整页（area 宽 120）计算。
      expect(terminal.paneWidth, 120, reason: '缩放期间应使用 layout.area 的宽度');
    });

    testWidgets('缺少 layout（无法取得 rect）时保持默认宽度 80（spec.md:75 回退规则）', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        settle: false,
      );

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      final terminal = tester.widget<AnsiTextView>(find.byType(AnsiTextView));
      // _viewNotifier 默认 paneWidth 为 80（_TerminalViewData 默认值）。
      expect(terminal.paneWidth, 80, reason: '无法取得 rect 时按默认宽度 80 计算 AutoFit');
    });
  });
}
