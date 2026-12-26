/// herdr_scrollback_link_reader.dart 的测试。
///
/// [HerdrScrollbackLinkReader] 内部使用 `Timer` 实现停止等待 400ms、开始间隔
/// 2 秒、busy 重试 2 秒，因此利用 `flutter_test` 的
/// `TestWidgetsFlutterBinding` 包裹测试主体的 FakeAsync 区域
///（使用 `testWidgets` 但不 pump 任何 widget，
/// 通过 `tester.pump(duration)` 推进定时器）。
///
/// `HerdrScrollbackLinkReader` 默认的 `clock`（`DateTime.now`）是真实墙钟，
/// FakeAsync 只虚拟化 `Timer` 而不虚拟化裸的 `DateTime.now()`
///（它只替换经由 `package:clock` 的 `clock.now()` 调用）。
/// 因此验证 2 秒开始间隔的测试向 `clock:` 注入手动推进的
/// `now`（与 `herdr_caret_snapshot_reader_test.dart` 相同手法）。
/// [advance] 将 `now` 与虚拟定时器同时推进相同的量。
library;

import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/scrollback_link_reader_fixture.dart';

void main() {
  setUp(setUpScrollbackLinkReaderFixture);

  testWidgets('停止 400ms 后只往返一次', (tester) async {
    final reader = makeReader();
    var updateCount = 0;
    updates.add(() => updateCount++);

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    expect(runner.calls, 0);

    await advance(tester, const Duration(milliseconds: 399));
    expect(runner.calls, 0);

    await advance(tester, const Duration(milliseconds: 1));
    await tester.pump();
    expect(runner.calls, 1);
    expect(updateCount, 1);
  });

  testWidgets('400ms 内的连续调用合并为一次并使用最新范围', (tester) async {
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 200));
    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 399));
    expect(runner.calls, 0);

    await advance(tester, const Duration(milliseconds: 1));
    await tester.pump();
    expect(runner.calls, 1);
    // bottom=199 → offset = 200-1-199 = 0（最新范围）。
    expect(runner.offsetsPerCall.single, contains(0));
  });

  testWidgets('距上次开始不足 2 秒的停止合并为一次并使用最新范围（trailing-edge）', (tester) async {
    final reader = makeReader();
    var updateCount = 0;
    updates.add(() => updateCount++);

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 1 秒后（距上次开始不足 2 秒）在另一范围停止。
    await advance(tester, const Duration(milliseconds: 600));
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    // 距上次开始尚未满 2 秒，因此不往返。
    expect(runner.calls, 1);

    // 距上次开始已满 2 秒。
    await advance(tester, const Duration(seconds: 1));
    await tester.pump();
    expect(runner.calls, 2);
    // top=0,bottom=19 → offset = 200-1-19 = 180。
    expect(runner.offsetsPerCall.last, contains(180));
    expect(updateCount, 2);
  });

  testWidgets('busy 在 2 秒后只重试一次', (tester) async {
    var callCount = 0;
    runner.onRun = (offsets) {
      callCount++;
      if (callCount == 1) {
        throw const HerdrCaretHelperException(
          HerdrCaretHelperFailure.execFailed,
          'busy',
          null,
          HerdrHelperErrorKind.busy,
        );
      }
      return ScrollbackLinksResult(
        windows: [
          for (final offset in offsets)
            ScrollbackLinkWindow(
              requestedOffset: offset,
              actualOffset: offset,
              hyperlinks: const PaneHyperlinks(
                frameWidth: 80,
                frameHeight: 0,
                links: [],
                rowFingerprints: {},
                truncated: false,
              ),
            ),
        ],
        restore: ScrollbackLinkRestore.exact,
      );
    };
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 不足 2 秒不重试。
    await advance(tester, const Duration(milliseconds: 1999));
    expect(runner.calls, 1);

    await advance(tester, const Duration(milliseconds: 1));
    await tester.pump();
    expect(runner.calls, 2);

    // 重试后再推进更多时间也不会发生第 3 次调用（只重试一次）。
    await advance(tester, const Duration(seconds: 5));
    expect(runner.calls, 2);
  });

  testWidgets('后台期间往返次数为 0', (tester) async {
    active = false;
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();
    expect(runner.calls, 0);
  });

  testWidgets('captureTargetIdentity() 为 null 时不往返', (tester) async {
    identity = null;
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();
    expect(runner.calls, 0);
  });

  testWidgets('cancelPending 丢弃等待中的获取', (tester) async {
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 100));
    reader.cancelPending();
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();
    expect(runner.calls, 0);
  });
}
