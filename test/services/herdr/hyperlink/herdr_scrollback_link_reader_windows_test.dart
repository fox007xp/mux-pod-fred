/// herdr_scrollback_link_reader.dart 的测试（窗口计算与缓存反映）。
///
/// 确认从显示范围请求的窗口个数与位置、frame 行数的继承、已获取范围的
/// 处理、对齐结果的缓存反映。共享状态与辅助函数
/// 在 `helpers/scrollback_link_reader_fixture.dart` 中。
library;

import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/scrollback_link_reader_fixture.dart';

void main() {
  setUp(setUpScrollbackLinkReaderFixture);

  testWidgets('已获取的范围不重复获取', (tester) async {
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);
    // R=20（pane.rows），显示范围行数也是 20（180..199），未超过 R，
    // 因此是单窗口。a = 200-1-199 = 0。
    expect(runner.offsetsPerCall.single, [0]);

    // 在同一范围再次停下（2 秒后）。
    await advance(tester, const Duration(seconds: 2));
    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    // offset 0 已获取，因此没有窗口、不往返。
    expect(runner.calls, 1);
  });

  testWidgets('truncated 的窗口（被拒绝的窗口、因输出量放不下的窗口）不算已获取，下次停下时重新获取', (
    tester,
  ) async {
    runner.onRun = (offsets) => ScrollbackLinksResult(
      windows: [
        for (final offset in offsets)
          ScrollbackLinkWindow(
            requestedOffset: offset,
            actualOffset: offset,
            hyperlinks: const PaneHyperlinks(
              frameWidth: 80,
              frameHeight: 20,
              links: [],
              rowFingerprints: {},
              truncated: true,
            ),
          ),
      ],
      restore: ScrollbackLinkRestore.exact,
    );
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);
    expect(cache.hasFetched(0), isFalse);

    // 在同一范围再次停下（2 秒后）: truncated 的窗口会被重新获取。
    await advance(tester, const Duration(seconds: 2));
    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 2);
    expect(runner.offsetsPerCall.last, [0]);

    // 没有新的停止时，即使经过时间也不重新获取。
    await advance(tester, const Duration(seconds: 10));
    await tester.pump();
    expect(runner.calls, 2);
  });

  testWidgets('显示范围不超过 R 行时为单窗口', (tester) async {
    final reader = makeReader();
    // R=20（默认）、top=0..19（显示范围 20 行）未超过 R，因此为单窗口。
    // a = 200-1-19 = 180。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.offsetsPerCall.single, [180]);
  });

  testWidgets('显示范围超过 R 且不超过 2R 时为 2 个窗口', (tester) async {
    // R=10（pane 的 viewport 行数）。显示范围 15 行（top=185..199）
    // 超过 R(10) 且不超过 2R(20)，因此只有 a、a+R 两个窗口（第 3 个窗口 a+2R
    // 不请求）。
    rows = 10;
    final reader = makeReader();
    reader.onViewportSettled(snap(1), 200, (top: 185, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    // a = 200-1-199 = 0, a+R = 10。
    expect(runner.offsetsPerCall.single, [0, 10]);
  });

  testWidgets('多窗口: 显示范围超过 2R 时请求 a、a+R、a+2R（上限 3 个）', (tester) async {
    // R=10（pane 的 viewport 行数）。显示范围 100 行（top=100..199）
    // 超过 2R(20)，因此请求 a、a+R、a+2R 共 3 个窗口
    // （单次最多取 3 个窗口＝viewport 行数 × 3 行）。
    rows = 10;
    final reader = makeReader();
    reader.onViewportSettled(snap(1), 1000, (top: 100, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    // a = 1000-1-199 = 800, a+R=810, a+2R=820（都小于 lineCount）。
    expect(runner.offsetsPerCall.single, [800, 810, 820]);
  });

  testWidgets('显示范围超过 3R 也仍是 3 个窗口不增加（上限 3）', (tester) async {
    // R=10。即使显示范围 35 行（超过 3R=30），窗口仍是 a、a+R、a+2R
    // 这 3 个（第 4 个 a+3R 不请求）。
    rows = 10;
    final reader = makeReader();
    reader.onViewportSettled(snap(1), 1000, (top: 165, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    // a = 1000-1-199 = 800, a+R=810, a+2R=820。
    expect(runner.offsetsPerCall.single, [800, 810, 820]);
  });

  testWidgets('窗口平铺的 R，若有最近一次 helper 实测的 frame 行数'
      '（ScrollbackLinkCache.lastFrameRows），则最优先用它'
      '（即使 pane.rows 仍为 20 也被忽略）', (tester) async {
    // 把 helper 实际使用的行数（7）直接设置到缓存
    // （假定是最近一次往返得到的值）。
    cache.resetIfNeeded(identity: identity, generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 999,
      linksByBodyLine: const {},
      frameRows: 7,
    );
    final reader = makeReader();

    // pane.rows 仍为默认的 20（若 _resolveWindowRowSpan 优先 lastFrameRows
    // 则应被忽略）。显示范围 100 行在 R=7 时上限 3 个窗口
    // （ceil(100/7)=15 被 3 封顶），间隔为 7。
    reader.onViewportSettled(snap(1), 1000, (top: 100, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    // a = 1000-1-199 = 800。间隔 7，即 a、a+7、a+14。
    expect(runner.offsetsPerCall.single, [800, 807, 814]);
  });

  testWidgets('窗口平铺的 R，若没有 lastFrameRows 而有 viewportRows，则用它'
      '（即使 pane.rows 仍为 20 也被忽略'
      '）', (tester) async {
    viewportRows = 5;
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 1000, (top: 100, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    // a = 1000-1-199 = 800。间隔 5，即 a、a+5、a+10。
    expect(runner.offsetsPerCall.single, [800, 805, 810]);
  });

  testWidgets('viewportRows 小于等于 0 时也原样透传，但最终回退到 pane.rows'
      '（构造 viewportRows 的 parser 侧不做归一化，假定 0 也原样传入）', (tester) async {
    viewportRows = 0;
    rows = 10;
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 1000, (top: 100, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    // viewportRows=0 视为无效跳过，使用 pane.rows=10。
    expect(runner.offsetsPerCall.single, [800, 810, 820]);
  });

  testWidgets('helper 实际使用的 frame 行数与 requested rows 不同，下次'
      '窗口平铺也不出现间隙（helper 优先用真实 '
      'pty 尺寸，以不同于 Dart 请求的 rows=20 的 7 行返回'
      '时，下一次往返以这 7 行为基准无缝排列）', (tester) async {
    bodyLines = ['alpha', 'bravo', 'charlie', 'delta', 'echo'];
    // helper 与请求（rows=20）无关，返回实际使用的行数 7。
    runner.onRun = (offsets) => ScrollbackLinksResult(
      windows: [
        for (final offset in offsets)
          ScrollbackLinkWindow(
            requestedOffset: offset,
            actualOffset: offset,
            hyperlinks: const PaneHyperlinks(
              frameWidth: 80,
              frameHeight: 7, // 与请求的 rows=20 不同的实测值
              links: [],
              rowFingerprints: {},
              truncated: false,
            ),
          ),
      ],
      restore: ScrollbackLinkRestore.exact,
    );
    final reader = makeReader();

    // 第 1 次: 单窗口（显示范围 20 行未超过 pane.rows=20）。
    reader.onViewportSettled(snap(1), 1000, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.offsetsPerCall.single, [800]);
    expect(cache.lastFrameRows, 7);

    // 第 2 次: 第 1 次实测（frameRows=7）反映到下一次窗口计算，间隔 7
    // 无缝排列（不会变成使用 pane.rows=20 时的间隔 20）。
    // 窗口计算本身是 [800, 807, 814]，但 800 在第 1 次已获取，
    // 因“已获取的范围不重复获取”而被排除，实际请求
    // 的是 [807, 814]（间隔 7 不变＝无间隙）。
    reader.onViewportSettled(snap(1), 1000, (top: 100, bottom: 199));
    await advance(tester, const Duration(seconds: 2));
    await tester.pump();
    expect(runner.offsetsPerCall.last, [807, 814]);
  });

  testWidgets('最近采用的 k（lastK）会继承到下一次窗口计算（k_est）', (tester) async {
    // 把上一次快照中已采用的 k=3 直接设置到缓存
    // （k_est 是同一快照中最后采用的 k）。
    cache.resetIfNeeded(identity: identity, generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 999,
      linksByBodyLine: const {},
      k: 3,
    );
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    // a = (200-1-199) + k_est(3) = 3（显示范围 20 行未超过 R=20，
    // 因此为单窗口）。offset 999 已获取，但 offset 3 未获取，
    // 因此会往返。
    expect(runner.offsetsPerCall.single, [3]);
  });

  testWidgets('对齐成功的窗口结果会反映到缓存', (tester) async {
    bodyLines = ['alpha', 'bravo', 'charlie', 'delta', 'echo'];
    runner.onRun = (offsets) => ScrollbackLinksResult(
      windows: [
        ScrollbackLinkWindow(
          requestedOffset: offsets.single,
          actualOffset: offsets.single,
          hyperlinks: PaneHyperlinks(
            frameWidth: 80,
            frameHeight: 5,
            links: const [
              PaneHyperlink(
                url: 'https://example.test',
                ranges: [PaneHyperlinkRange(row: 2, startCol: 0, endCol: 6)],
              ),
            ],
            rowFingerprints: {
              for (var i = 0; i < 5; i++)
                i: HerdrRowFingerprint.rowFingerprint(bodyLines[i])!,
            },
            truncated: false,
          ),
        ),
      ],
      restore: ScrollbackLinkRestore.exact,
    );
    var updateCount = 0;
    updates.add(() => updateCount++);
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 5, (top: 0, bottom: 4));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    expect(updateCount, 1);
    expect(cache.generation, 1);
    // frameRow=2, windowOffset=0, frameRows=5, bodyLineCount=5, k=0 →
    // d = 0+(5-1-2)=2, i=(5-1-2)+0=2 → charlie 行。
    expect(cache.linksByBodyLine[2], isNotNull);
    expect(cache.linksByBodyLine[2]!.single.url, 'https://example.test');
  });
}
