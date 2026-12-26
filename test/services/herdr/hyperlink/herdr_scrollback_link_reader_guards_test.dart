/// herdr_scrollback_link_reader.dart 的测试（世代守卫与中断）。
///
/// 验证在重建、快照替换、重连、`cancelPending`、`endSession` 时
/// 会丢弃旧往返的结果，且往返不会一直卡住；
/// 共享的状态与辅助函数位于
/// `helpers/scrollback_link_reader_fixture.dart`。
library;

import 'dart:async';

import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/scrollback_link_reader_fixture.dart';

void main() {
  setUp(setUpScrollbackLinkReaderFixture);

  testWidgets('重建后（切换 pane）才到达的结果被丢弃（不调用 onUpdated）', (tester) async {
    runner.gate = Completer<void>();
    var updateCount = 0;
    updates.add(() => updateCount++);
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 往返过程中切换 pane。
    paneId = 'w1:t1:p2';
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();

    expect(updateCount, 0);
    expect(cache.linksByBodyLine, isEmpty);
  });

  testWidgets('快照替换后（generation 不一致）才到达的结果被丢弃', (tester) async {
    runner.gate = Completer<void>();
    var updateCount = 0;
    updates.add(() => updateCount++);
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 往返过程中切换到新快照。
    cache.resetIfNeeded(identity: Object(), generation: 2);
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();

    expect(updateCount, 0);
  });

  testWidgets('重连（pane、generation 不变，仅 identity 变化）后到达的结果被丢弃', (tester) async {
    runner.gate = Completer<void>();
    var updateCount = 0;
    updates.add(() => updateCount++);
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 往返过程中发生重连: paneId、cache.generation 不变，
    // 只有 `currentSnapshotIdentity()` 返回的 identity 对象
    // 发生变化（epoch / adapter 替换）。
    identity = Object();
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();

    expect(updateCount, 0);
    expect(cache.linksByBodyLine, isEmpty);
  });

  testWidgets('endSession 销毁缓存，并丢弃往返中的结果', (tester) async {
    runner.gate = Completer<void>();
    var updateCount = 0;
    updates.add(() => updateCount++);
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    reader.endSession();
    expect(cache.generation, isNull);

    runner.gate!.complete();
    await tester.pump();
    await tester.pump();

    expect(updateCount, 0);
    expect(cache.linksByBodyLine, isEmpty);
  });

  testWidgets('cancelPending 之后，即使往返中返回 busy 也不预约重试', (tester) async {
    runner.gate = Completer<void>();
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 在往返过程中（helper 调用中）被取消。
    reader.cancelPending();

    // 打开 gate 并返回 busy 异常。
    runner.onRun = (offsets) => throw const HerdrCaretHelperException(
      HerdrCaretHelperFailure.execFailed,
      'busy',
      null,
      HerdrHelperErrorKind.busy,
    );
    runner.gate!.complete();
    await tester.pump();

    // 因为已取消，不会预约 busy 重试。即使过了 5 秒
    // 也不会发生第 2 次往返。
    await advance(tester, const Duration(seconds: 5));
    expect(runner.calls, 1);
  });

  testWidgets('在 busy 重试等待期间调用 cancelPending，往返也不会一直卡住'
      '（busy retry cancel leaves fetch stuck 的回归）', (tester) async {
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

    // 1. 第 1 次返回 busy。
    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 2. 在等待 busy 重试（2 秒后）期间调用 cancelPending。
    // 此时 `_busyRetryTimer` 被 cancel，但修复前等待用的
    // Completer 不会完成，`_runFetch` 的 await 一直不返回。
    reader.cancelPending();

    // 3. 把时钟推进 5 秒（超过 busyRetryDelay 的 2 秒）。
    await advance(tester, const Duration(seconds: 5));
    await tester.pump();

    // 因为已取消，重试本身不会发生（仍为 1 次）。
    expect(runner.calls, 1);

    // 4. 在尚未获取的范围（offset 180）上 settle。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();

    // 5. 发生第 2 次往返。修复前 `_fetchInFlight` 一直为 true，
    // `_scheduleOrRunFetch` 总是提前 return，这里
    // 永远不会发生（runner.calls 保持为 1）。
    expect(runner.calls, 2);
  });

  testWidgets('在重试的 helper 执行中（等待 gate）时调用 cancelPending，'
      '第 2 次往返也不会并行开始（single-flight 违规的回归）', (tester) async {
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

    // 1. 第 1 次返回 busy。
    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    // 2. 让重试（2 秒后）的 helper 调用停在执行中（gate）。
    runner.gate = Completer<void>();
    await advance(tester, const Duration(seconds: 2));
    await tester.pump();
    expect(runner.calls, 2); // 重试的调用已开始（等待 gate 中）。

    // 3. 在重试的 helper 仍在执行时调用 cancelPending。
    reader.cancelPending();

    // 4. 在另一个范围（尚未获取的 offset 180）上 settle。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();

    // 确认 single-flight 得到遵守: 在重试的 helper 仍被 gate
    // 拦住期间，不会开始第 2 次往返（也不会出现第 3 次调用，
    // 修复前这里 calls 会变成 3）。
    expect(runner.calls, 2);

    // 5. 让重试的 helper 完成（打开 gate）。
    runner.gate!.complete();
    await tester.pump();

    // 确认未发生异常（修复前会重复 complete Completer
    // 而抛出 `Bad state: Future already completed`）。
    expect(tester.takeException(), isNull);

    // 6. 重试结束后，在新的 pending（offset 180）上会开始
    // 下一次往返。
    await tester.pump();
    expect(runner.calls, 3);
    expect(runner.offsetsPerCall.last, contains(180));
  });

  testWidgets('在 busy 重试等待期间调用 endSession，往返也不会一直卡住', (tester) async {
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

    // 在 busy 重试等待期间，endSession（界面销毁、退出滚动模式）
    // 被调用。与 cancelPending 一样需要中断等待。
    reader.endSession();
    expect(cache.generation, isNull);

    await advance(tester, const Duration(seconds: 5));
    await tester.pump();
    expect(runner.calls, 1);

    // 在新会话上 settle 后，往返可以恢复
    // （修复前 _fetchInFlight 一直为 true，这里不会发生）。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 2);
  });

  testWidgets('往返过程中到达的通知，在往返完成后合并为 1 次获取（单次执行）', (tester) async {
    runner.gate = Completer<void>();
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1); // 等待 gate，尚未返回

    // 往返中（等待 gate）到达新的停止通知。即使超过 2 秒的开始间隔，
    // 只要有进行中的往返就不新开（不会同时执行第 2 条）。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    await advance(tester, const Duration(seconds: 3));
    expect(runner.calls, 1);

    // 往返完成后，在 trailing-edge 只获取一次最新范围。
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(runner.calls, 2);
    // top=0,bottom=19 → offset = 200-1-19 = 180。
    expect(runner.offsetsPerCall.last, contains(180));
  });

  testWidgets('cancelPending 之后到达的新通知，在旧往返完成后获取', (tester) async {
    runner.gate = Completer<void>();
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1); // 等待 gate

    // 往返过程中被取消（退出滚动模式、切换 pane 等）。
    reader.cancelPending();

    // 紧接着到达新会话的停止通知。
    reader.onViewportSettled(snap(1), 200, (top: 0, bottom: 19));
    await advance(tester, const Duration(milliseconds: 400));
    // 旧往返仍在等待 gate，因此第 2 条还没开始
    // （single-flight）。
    expect(runner.calls, 1);

    // 旧往返完成（因 token 不一致结果被丢弃，但 finally 会
    // 不论 token 都会拾取新会话的 pending）。
    runner.gate!.complete();
    await tester.pump();
    await tester.pump();

    // 经过开始间隔（2 秒）后只获取一次新范围。
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();
    expect(runner.calls, 2);
    // top=0,bottom=19 → offset = 200-1-19 = 180。
    expect(runner.offsetsPerCall.last, contains(180));
  });

  testWidgets('endSession 之后，往返完成时不会开始新的往返', (tester) async {
    runner.gate = Completer<void>();
    final reader = makeReader();

    reader.onViewportSettled(snap(1), 200, (top: 180, bottom: 199));
    await advance(tester, const Duration(milliseconds: 400));
    await tester.pump();
    expect(runner.calls, 1);

    reader.endSession();

    runner.gate!.complete();
    await tester.pump();
    await tester.pump();
    await advance(tester, const Duration(seconds: 3));
    await tester.pump();
    expect(runner.calls, 1); // 第 2 条不会开始
  });
}
