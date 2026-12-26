import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlink, PaneHyperlinkRange, PaneHyperlinks;
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';
import 'helpers/scroll_send_test_helpers.dart' show enterMode, mode;
import 'helpers/herdr_experimental_settings.dart';

/// 测试用: 常规显示的超链接 reader（herdr OSC 8 超链接
/// 实验功能）。与 caret 用的 fake reader 同型。
class _FakeHerdrHyperlinkReader implements HerdrHyperlinkReader {
  _FakeHerdrHyperlinkReader({this.linksOf});

  /// pane ID → hyperlinks（null 表示获取失败/不支持）。每次调用都会重新求值。
  final PaneHyperlinks? Function(String paneId)? linksOf;

  /// [read] 的调用次数。
  int calls = 0;

  @override
  Future<PaneHyperlinks?> read({
    required String paneId,
    required int cols,
    required int rows,
  }) async {
    calls++;
    return linksOf?.call(paneId);
  }
}

/// 单个链接的 [PaneHyperlinks] 简易构造函数。
PaneHyperlinks _linksWithUrl(
  String url, {
  int frameWidth = 120,
  int frameHeight = 24,
}) => PaneHyperlinks(
  frameWidth: frameWidth,
  frameHeight: frameHeight,
  links: [
    PaneHyperlink(
      url: url,
      ranges: const [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 3)],
    ),
  ],
);

void main() {
  group('TerminalScreen herdr caret (Phase 4)', () {
    group('herdr hyperlinks 的 poll → view 反映', () {
      testWidgets('仅 hyperlinks 的变化也计入 poll 的变更判定并反映到 view', (tester) async {
        // 模拟正文与 caret 不变、只有 hyperlinks 变化的 poll（若变更判定不加入
        // 链接的同值判定，正文相同而只有链接变化的更新就
        // 不会到达显示）。
        var currentUrl = 'https://example.com/a';
        final hyperlinkReader = _FakeHerdrHyperlinkReader(
          linksOf: (_) => _linksWithUrl(currentUrl),
        );
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          herdrHyperlinkReader: hyperlinkReader,
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        final dynamic state = tester.state(find.byType(TerminalScreen));
        final PaneHyperlinks? first = state.currentHyperlinksForTesting();
        expect(first, isNotNull, reason: '首次 poll 时应反映 hyperlinks');
        expect(first!.links.single.url, 'https://example.com/a');

        currentUrl = 'https://example.com/b';
        // 即使自适应轮询拉长了间隔，也能可靠抓到下一次 poll
        // （以超过 AdaptivePollingInterval.maxInterval=2000ms 的幅度推进）。
        await tester.pump(const Duration(milliseconds: 2100));

        final PaneHyperlinks? second = state.currentHyperlinksForTesting();
        expect(
          second,
          isNotNull,
          reason: '仅 hyperlinks 的变化也计入 poll 的变更判定并反映到 view',
        );
        expect(second!.links.single.url, 'https://example.com/b');
      });

      testWidgets('切换 pane 后不显示旧 pane 的 hyperlinks', (tester) async {
        final hyperlinkReader = _FakeHerdrHyperlinkReader(
          linksOf: (paneId) => paneId == 'w1:p1'
              ? _linksWithUrl('https://example.com/p1')
              : null,
        );
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          herdrHyperlinkReader: hyperlinkReader,
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        final dynamic state = tester.state(find.byType(TerminalScreen));
        expect(
          state.currentHyperlinksForTesting(),
          isNotNull,
          reason: '切换前应已反映 w1:p1 的 hyperlinks',
        );

        // pane 切换（herdr_sync.dart 的 switchTarget → _resetView 路径、
        // 与 caret 相同，按 identity/generation 清除）。
        state.switchHerdrTargetForTesting('w1:p2');
        await tester.pump();

        expect(
          state.currentHyperlinksForTesting(),
          isNull,
          reason: '切换 pane 后不应显示旧 pane 的 hyperlinks（_resetView）',
        );

        // 不仅切换后立即，
        // 切换后 in-flight/pending 的旧 pane 的 poll 结果即使稍后
        // 到达也不会被应用（identity/generation 重新比对），
        // 确认这一点。
        await tester.pump(const Duration(milliseconds: 2100));

        expect(
          state.currentHyperlinksForTesting(),
          isNull,
          reason:
              '切换 pane 后，即使推进时间，旧 pane 的 pending poll 结果也'
              '不会被反映',
        );
      });

      testWidgets('选择模式期间 hyperlinks 也会被缓冲', (tester) async {
        var currentUrl = 'https://example.com/select-a';
        final hyperlinkReader = _FakeHerdrHyperlinkReader(
          linksOf: (_) => _linksWithUrl(currentUrl),
        );
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          herdrHyperlinkReader: hyperlinkReader,
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        final dynamic state = tester.state(find.byType(TerminalScreen));
        final applied = state.currentHyperlinksForTesting();
        expect(applied, isNotNull);
        expect(applied!.links.single.url, 'https://example.com/select-a');

        await enterMode(tester, 'Select / Copy Text');
        expect(mode(tester), TerminalMode.select);
        expect(
          state.hasBufferedUpdateForTesting(),
          isFalse,
          reason: '刚进入 select 模式时缓冲应为空',
        );

        // 模拟选择模式期间只有 hyperlinks 变化的 poll。
        currentUrl = 'https://example.com/select-b';
        await tester.pump(const Duration(milliseconds: 2100));

        expect(
          state.hasBufferedUpdateForTesting(),
          isTrue,
          reason: '选择模式期间的 poll 应被缓冲，不直接反映到 view',
        );
        final buffered = state.bufferedHyperlinksForTesting();
        expect(buffered, isNotNull, reason: '选择模式期间 hyperlinks 也应被缓冲');
        expect(buffered!.links.single.url, 'https://example.com/select-b');
        expect(
          state.currentHyperlinksForTesting()!.links.single.url,
          'https://example.com/select-a',
          reason: '选择模式期间不应直接反映到 view（仅缓冲）',
        );
      });

      testWidgets('正文与 hyperlinks 都不变的 poll 不预约更新', (tester) async {
        final hyperlinkReader = _FakeHerdrHyperlinkReader(
          linksOf: (_) => _linksWithUrl('https://example.com/static'),
        );
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          herdrHyperlinkReader: hyperlinkReader,
          settle: false,
        );
        // 先确保首次反映（content、geometry 建立）完成后再订阅。
        await tester.pump(const Duration(milliseconds: 2100));

        final dynamic state = tester.state(find.byType(TerminalScreen));
        expect(state.currentHyperlinksForTesting(), isNotNull);

        var applyCount = 0;
        final unsubscribe = state.watchViewForTesting(() => applyCount++);
        addTearDown(unsubscribe);
        final callsBefore = hyperlinkReader.calls;

        // 正文、caret、hyperlinks 都不变，推进多个 poll 周期。
        await tester.pump(const Duration(milliseconds: 2100));
        await tester.pump(const Duration(milliseconds: 2100));

        expect(applyCount, 0, reason: '正文与 hyperlinks 都不变的 poll 不应预约 view 更新');
        // 确认 applyCount=0 不是“poll 本身
        // 已停止”造成的假 GREEN: 监视期间 poll
        // 确实执行过（calls 增加）。
        expect(
          hyperlinkReader.calls,
          greaterThan(callsBefore),
          reason: '监视期间 poll 本身应持续执行（用于验证内容不变时不预约）',
        );
      });
    });
  });
}
