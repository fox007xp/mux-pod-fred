/// `HerdrScrollbackLinkReader` 测试共享的 fixture。
///
/// `HerdrScrollbackLinkReader` 默认的 `clock`（`DateTime.now`）读取真实墙钟，
/// 而 FakeAsync 不会虚拟化裸 `DateTime.now()`。因此验证请求间隔判断的测试
/// 会通过 `clock:` 注入可手动推进的 [now]。
/// [advance] 同时把 [now] 与虚拟定时器推进相同的时长。
///
/// 各测试文件在 `setUp(setUpScrollbackLinkReaderFixture)` 中初始化共享状态。
library;

import 'dart:async';

import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_test/flutter_test.dart';

/// [HerdrScrollbackLinkHelperRunner] 的 fake。
class FakeScrollbackLinkRunner implements HerdrScrollbackLinkHelperRunner {
  int calls = 0;
  final List<List<int>> offsetsPerCall = [];

  /// 每次调用可替换返回的结果（默认返回空窗口）。
  ScrollbackLinksResult Function(List<int> offsets)? onRun;

  /// 设置后 [run] 会等待该 future 完成才返回（用于制造 in-flight 挂起状态）。
  Completer<void>? gate;

  @override
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  }) async {
    calls++;
    offsetsPerCall.add(offsetsFromBottom);
    final g = gate;
    if (g != null) await g.future;
    final handler = onRun;
    if (handler != null) return handler(offsetsFromBottom);
    return ScrollbackLinksResult(
      windows: [
        for (final offset in offsetsFromBottom)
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
  }
}

const _status = HerdrStatus(serverProtocol: 22, socket: '/tmp/herdr.sock');

late FakeScrollbackLinkRunner runner;
late ScrollbackLinkCache cache;
late List<void Function()> updates;
late bool active;
late String? paneId;
late int cols;
late int rows;
late int? viewportRows;
late Object? identity;
late int liveGeneration;
late List<String> bodyLines;
late DateTime now;

HerdrScrollbackLinkReader makeReader({
  Duration stopDebounce = const Duration(milliseconds: 400),
  Duration minInterval = const Duration(seconds: 2),
  Duration busyRetryDelay = const Duration(seconds: 2),
}) {
  return HerdrScrollbackLinkReader(
    runner: runner,
    cache: cache,
    status: () => _status,
    currentPane: () => paneId == null
        ? null
        : (paneId: paneId!, cols: cols, rows: rows, viewportRows: viewportRows),
    bodyLinesFor: () => bodyLines,
    onUpdated: () {
      for (final fn in updates) {
        fn();
      }
    },
    isActive: () => active,
    // 供 await 结束后重新核对 identity/generation。`identity`/`liveGeneration`
    // 由测试在往返途中改写来模拟重连（与现有用 `paneId` 测试切换窗格的手法相同）。
    currentSnapshotIdentity: () => liveGeneration == 0
        ? null
        : (identity: identity, generation: liveGeneration),
    stopDebounce: stopDebounce,
    minInterval: minInterval,
    busyRetryDelay: busyRetryDelay,
    clock: () => now,
  );
}

/// 每个测试开始前调用，把共享状态重置为默认值。
void setUpScrollbackLinkReaderFixture() {
  runner = FakeScrollbackLinkRunner();
  cache = ScrollbackLinkCache();
  updates = [];
  active = true;
  paneId = 'w1:t1:p1';
  cols = 80;
  // 窗格视口行数（R）。现有许多测试默认设为与显示范围相同的 20，
  // 使「单窗口（显示范围不超过 R）」成为基准场景。
  rows = 20;
  // viewportRows 默认 null（用于回归验证未设置时的原有行为），各测试可按需覆盖。
  viewportRows = null;
  identity = Object();
  liveGeneration = 1;
  bodyLines = List.generate(200, (i) => 'line $i');
  now = DateTime(2024, 1, 1);
}

({Object? identity, int generation}) snap(int generation) =>
    (identity: identity, generation: generation);

/// 把 `now`（注入 reader 的 clock）和 FakeAsync 的虚拟定时器推进相同的时间量。
Future<void> advance(WidgetTester tester, Duration d) async {
  now = now.add(d);
  await tester.pump(d);
}
