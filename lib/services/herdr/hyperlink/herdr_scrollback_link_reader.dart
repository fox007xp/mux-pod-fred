/// 滚动模式的链接读取服务。
///
/// 由 [TerminalScrollFollowController.onViewportSettled] 调用：
/// - 停止等待 400ms（[stopDebounce]）：连续调用期间不断重置等待
/// - 开始间隔 2 秒（[minInterval]）：若距上次往返开始不足 2 秒，等到满 2 秒后
///   只取最新范围（trailing-edge，合并为 1 次）
/// - single-flight：往返进行中（包括等待 `busy` 重试）不发起新往返；其间收到的
///   通知记入 [_pending]，在当前往返刚结束后以 trailing-edge 合并取一次
/// - 窗口计算：a =（正文行数 − 1 − 可见范围下端）+ k_est。R 按优先级
///   「最近一次 helper 结果实测 frame 行数（[ScrollbackLinkCache.lastFrameRows]）>
///   [HerdrScrollbackLinkCurrentPane.viewportRows] >
///   [HerdrScrollbackLinkCurrentPane.rows]」解析（因为 helper 现在优先使用 Dart 侧
///   传入的真实 pty 尺寸，所以 R 跟随 helper 实际使用的行数，而不是 pane 视口行数估计值）。
///   可见行数 <= R 取 1 个窗口，R < 行数 <= 2R 取 2 个，> 2R 取 3 个（`ceil(可见行数 / R)`
///   封顶于 [HerdrScrollbackLinkHelperManager.maxWindowCount]）。窗口按 a, a+R, a+2R …
///   无缝排列，以 [ScrollbackLinkCache.lastK] 作为 k_est 估计值，排除已获取过的窗口
/// - 执行一次 `HerdrScrollbackLinkHelperRunner.run`，将结果经多数决对齐
///   （[resolveHerdrHyperlinkAlignedLinks]）写入 [ScrollbackLinkCache]
/// - null identity 前置条件：`snapshotIdentity.identity` 为 `null` 时不发起往返
///   （不依赖 `HerdrController.isCurrentIdentity(null)` 返回 `true` 这一已知陷阱，reader 自行防御）
/// - 重连 / 切换 pane 丢弃：await 后重新核对 pane identity、snapshot generation 与
///   snapshot identity（[currentSnapshotIdentity]，用于检测重连时未跨 generation
///   但 identity 变化的情况，形状与 `TerminalScrollFollowController.currentSnapshotIdentity` 相同），
///   不一致则丢弃结果（不调用 onUpdated）
/// - session token：[cancelPending] / [endSession] 推进内部 token，进行中的往返
///   （含 `busy` 重试等待）即使完成或恢复也不应用结果（取消后到达的结果直接丢弃）
/// - `busy` 在 2 秒后只重试一次
/// - 取消（[cancelPending]）：退出滚动模式、切换 pane、断连、切后台任一发生时丢弃等待中的获取。
///   已执行中的往返让它跑完，结果通过 session token 与 identity 核对丢弃（因为 helper 端需要跑完以恢复位置）
/// - 后台期间（[isActive] 为 `false`）往返次数为 0
///
/// 获取失败不抛异常，放弃本次链接（best-effort）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../backend/domain/pane_frame_reader.dart' show PaneHyperlinks;
import '../caret/herdr_caret_helper_types.dart';
import '../herdr_models.dart';
import 'herdr_hyperlink_alignment.dart';
import 'herdr_scrollback_link_helper_manager.dart';
import 'scrollback_link_cache.dart';

/// 滚动模式下当前目标 pane（id、宽度、viewport 行数）。
///
/// 每次调用返回最新值（reader 不自行保存）。无法获取时为 `null`（本次不往返）。
///
/// 字段名与既有 `HerdrCaretSnapshotReader.read({paneId, cols, rows})`
/// （`herdr_caret_snapshot_reader.dart`）保持一致。
///
/// [rows] 是窗口计算中 R 的最终回退值（helper frame 行数，即 pane viewport 行数的估计值）。
/// helper 端从 `pane.get` 的 `scroll.viewport_rows` 决定实际行数，而 MuxPod 侧计算窗口需要
/// 预先估计 R，因此先原样传入 pane 当前 viewport 行数。
///
/// [viewportRows] 是从 `scroll.viewport_rows`（herdr status）经另一条路径传入的更准确估计值
/// （配合 helper 现在优先使用真实 pty 尺寸而新增）。`_computeOffsets` 的 R 按优先级
/// 「最近一次 helper 结果实测 frame 行数（[ScrollbackLinkCache.lastFrameRows]）> [viewportRows] > [rows]」解析。
/// 获取不到或 <= 0 时为 `null`（回退到下一候选值）。
typedef HerdrScrollbackLinkCurrentPane = ({
  String paneId,
  int cols,
  int rows,
  int? viewportRows,
});

class HerdrScrollbackLinkReader {
  /// 停止等待（滚动停止 400ms 时）。
  static const Duration defaultStopDebounce = Duration(milliseconds: 400);

  /// 开始间隔（距上次开始至少 2 秒）。
  static const Duration defaultMinInterval = Duration(seconds: 2);

  /// `busy` 时的重试等待（busy 在 2 秒后只重试一次）。
  static const Duration defaultBusyRetryDelay = Duration(seconds: 2);

  /// helper 执行超时
  /// （与 [HerdrScrollbackLinkHelperManager.defaultRunTimeout] 相同的默认值）。
  static const Duration defaultTimeout = Duration(milliseconds: 3200);

  final HerdrScrollbackLinkHelperRunner _runner;
  final ScrollbackLinkCache _cache;
  final HerdrStatus? Function() _status;
  final HerdrScrollbackLinkCurrentPane? Function() _currentPane;
  final List<String> Function() _bodyLinesFor;
  final void Function() _onUpdated;
  final bool Function() _isActive;
  final ({Object? identity, int generation})? Function()
  _currentSnapshotIdentity;
  final Duration _stopDebounce;
  final Duration _minInterval;
  final Duration _busyRetryDelay;
  final Duration _timeout;
  final DateTime Function() _clock;

  Timer? _debounceTimer;
  Timer? _intervalTimer;
  Timer? _busyRetryTimer;
  DateTime? _lastStartedAt;
  _PendingSettle? _pending;

  /// 等待 `busy` 重试期间（直到 [_busyRetryTimer] 触发），[_attempt] 正在
  /// `await` 的 Completer。由于它只会由 [_busyRetryTimer] 回调完成，若
  /// [cancelPending] / [endSession] 在等待期间只 cancel Timer，这个 Completer 将永不完成、
  /// `_runFetch` 的 `await` 不会返回（`_fetchInFlight` 一直为 true，之后无法再发起往返）。
  /// 因此在 [cancelPending] 中随 Timer 一起 complete 它。
  ///
  /// 只在 Timer 等待期间持有。在 [_busyRetryTimer] 触发的那一刻（即重试的 helper 调用
  /// 开始执行的时刻）立刻重置为 `null`。之后它恢复为普通的「执行中的往返（[_attempt]
  /// 正在 `await`）」，不再受 [cancelPending] 影响而让它跑完（与既有方针「执行中的往返
  /// （[_runFetch] 的 await 中）不取消」保持一致）。若这里一直保留引用，single-flight
  /// 就会被破坏，还会触发 `Future already completed`。
  Completer<void>? _busyRetryDone;

  /// 是否有进行中的往返（包括 `busy` 重试等待中）。
  /// 为 `true` 时不发起新往返（trailing-edge 保存在 [_pending]，往返刚结束就拾取）。
  bool _fetchInFlight = false;

  /// 每次 [cancelPending] / [endSession] 递增的世代 token。
  /// 进行中的往返（含 `busy` 重试等待）比较开始时的 token 与当前 token，不一致则不预约重试也不应用结果。
  int _sessionToken = 0;

  /// [runner]、[cache] 必填。以下参数为分离构建与接线，由 screen 层
  /// （`terminal_root_bindings.dart`）注入：
  /// - [status]：当前 `HerdrStatus`（不支持或未连接时为 `null`）
  /// - [currentPane]：当前目标 pane id、宽度、viewport 行数（无法获取时为 `null`）
  /// - [bodyLinesFor]：当前滚动模式显示的文本行（用于对齐 fingerprint 的原始行数组）
  /// - [onUpdated]：缓存更新后的重绘请求
  /// - [isActive]：是否不在后台（为 `false` 时不发起往返，预期传入 `() => !runtime.isInBackground`，不新增 port）
  /// - [currentSnapshotIdentity]：当前快照 identity（与
  ///   `TerminalScrollFollowController.currentSnapshotIdentity` 同形，用于 await 后重新核对）
  HerdrScrollbackLinkReader({
    required HerdrScrollbackLinkHelperRunner runner,
    required ScrollbackLinkCache cache,
    required HerdrStatus? Function() status,
    required HerdrScrollbackLinkCurrentPane? Function() currentPane,
    required List<String> Function() bodyLinesFor,
    required void Function() onUpdated,
    required bool Function() isActive,
    required ({Object? identity, int generation})? Function()
    currentSnapshotIdentity,
    Duration stopDebounce = defaultStopDebounce,
    Duration minInterval = defaultMinInterval,
    Duration busyRetryDelay = defaultBusyRetryDelay,
    Duration timeout = defaultTimeout,
    DateTime Function()? clock,
  }) : _runner = runner,
       _cache = cache,
       _status = status,
       _currentPane = currentPane,
       _bodyLinesFor = bodyLinesFor,
       _onUpdated = onUpdated,
       _isActive = isActive,
       _currentSnapshotIdentity = currentSnapshotIdentity,
       _stopDebounce = stopDebounce,
       _minInterval = minInterval,
       _busyRetryDelay = busyRetryDelay,
       _timeout = timeout,
       _clock = clock ?? DateTime.now;

  /// 由 [TerminalScrollFollowController.onViewportSettled] 调用
  /// （第 4 个参数 `visibleRange` 原样传入）。
  ///
  /// 不抛异常、同步受理（实际获取在内部异步执行）。
  void onViewportSettled(
    ({Object? identity, int generation}) snapshotIdentity,
    int lineCount,
    ({int top, int bottom}) visibleRange,
  ) {
    if (!_isActive()) {
      _log('background-skip');
      return;
    }
    _cache.resetIfNeeded(
      identity: snapshotIdentity.identity,
      generation: snapshotIdentity.generation,
    );
    _pending = _PendingSettle(
      snapshotIdentity: snapshotIdentity,
      lineCount: lineCount,
      visibleRange: visibleRange,
    );
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_stopDebounce, _onDebounceElapsed);
  }

  /// 丢弃等待中的获取（退出滚动模式、切换 pane、断连、切后台任一情况）。
  /// 不取消已执行中的往返（[_runFetch] 的 `await` 中，让 helper 跑完并恢复位置）。
  /// 推进 session token，使其既不应用结果也不预约重试。
  ///
  /// 若正处于 `busy` 重试等待中（[_busyRetryTimer] 触发前），不仅 cancel Timer，
  /// 还要 complete [_busyRetryDone]。否则 [_attempt] 的 `await` 不会返回，
  /// [_runFetch] 的 `finally`（将 `_fetchInFlight` 复位为 false 的逻辑）将永远不执行。
  void cancelPending() {
    _sessionToken++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _intervalTimer?.cancel();
    _intervalTimer = null;
    _busyRetryTimer?.cancel();
    _busyRetryTimer = null;
    final busyRetryDone = _busyRetryDone;
    _busyRetryDone = null;
    if (busyRetryDone != null && !busyRetryDone.isCompleted) {
      busyRetryDone.complete();
    }
    _pending = null;
  }

  /// 退出滚动模式。丢弃等待中的获取并清空缓存
  /// （缓存在快照替换和退出滚动模式时都会被清空）。
  void endSession() {
    cancelPending();
    _cache.clear();
  }

  /// 销毁（页面销毁时），执行与 [endSession] 相同的清理。
  void dispose() {
    endSession();
  }

  void _onDebounceElapsed() {
    _debounceTimer = null;
    _scheduleOrRunFetch();
  }

  void _scheduleOrRunFetch() {
    if (!_isActive()) {
      _log('background-skip');
      return;
    }
    if (_fetchInFlight) {
      // // 有进行中的往返时不发起新往返。_pending 已被
      //       // onViewportSettled 更新为最新值，往返结束后的
      //       // trailing-edge（_runFetch 的 finally）会拾取它。
      return;
    }
    final pending = _pending;
    if (pending == null) return;

    final now = _clock();
    final last = _lastStartedAt;
    final remaining = last == null
        ? Duration.zero
        : _minInterval - now.difference(last);
    if (remaining > Duration.zero) {
      // // trailing-edge：若定时器已在运行则不重新创建
      //       // （_pending 已被 onViewportSettled 更新为最新值）。
      _intervalTimer ??= Timer(remaining, () {
        _intervalTimer = null;
        _scheduleOrRunFetch();
      });
      return;
    }

    _pending = null;
    unawaited(_runFetch(pending));
  }

  Future<void> _runFetch(_PendingSettle pending) async {
    if (!_isActive()) {
      _log('background-skip');
      return;
    }
    final identity = pending.snapshotIdentity.identity;
    if (identity == null) {
      // // captureTargetIdentity() 为 null（未连接或缓存未建立）。
      //       // isCurrent(null) 有返回 true 的已知陷阱，因此在这里
      //       // 由 reader 自行防御。
      _log('no-identity');
      return;
    }
    final status = _status();
    if (status == null) {
      _log('no-status');
      return;
    }
    final pane = _currentPane();
    if (pane == null) {
      _log('no-pane');
      return;
    }

    final generation = pending.snapshotIdentity.generation;
    final offsets = _computeOffsets(
      lineCount: pending.lineCount,
      visibleRange: pending.visibleRange,
      paneRows: _resolveWindowRowSpan(pane),
    ).where((offset) => !_cache.hasFetched(offset)).toList();
    if (offsets.isEmpty) return; // 仅排除已获取的范围

    // // 从这里到往返结束（含 busy 重试）限定为单次执行。
    _fetchInFlight = true;
    final token = _sessionToken;
    try {
      await _attempt(
        pane: pane,
        status: status,
        identity: identity,
        generation: generation,
        offsets: offsets,
        token: token,
        isBusyRetry: false,
      );
    } finally {
      _fetchInFlight = false;
      // // 拾取等待中的 trailing-edge。
      //       // 不要求 token 一致：cancelPending/endSession 也会清空 _pending，
      //       // 所以如果这里 _pending 仍有值，说明是旧往返结束后到达的「新会话」通知，应当拾取。
      //       // _scheduleOrRunFetch 会自行判断 isActive 与 _pending==null，
      //       // 因此在 endSession 刚结束（_pending == null）或后台时不会执行任何操作。
      _scheduleOrRunFetch();
    }
  }

  /// 单次往返（含 `busy` 重试）。[token] 若已因 [cancelPending] /
  /// [endSession] 而推进，则既不预约重试也不应用结果。
  Future<void> _attempt({
    required HerdrScrollbackLinkCurrentPane pane,
    required HerdrStatus status,
    required Object identity,
    required int generation,
    required List<int> offsets,
    required int token,
    required bool isBusyRetry,
  }) async {
    _lastStartedAt = _clock();
    final ScrollbackLinksResult result;
    try {
      result = await _runner.run(
        status: status,
        paneId: pane.paneId,
        cols: pane.cols,
        offsetsFromBottom: offsets,
        timeout: _timeout,
      );
    } on HerdrCaretHelperException catch (e) {
      if (token != _sessionToken) {
        _log('discarded-cancelled');
        return;
      }
      if (!isBusyRetry && e.helperErrorKind == HerdrHelperErrorKind.busy) {
        _log('busy-retry');
        final retryDone = Completer<void>();
        // // 为了让 [cancelPending] / [endSession] 在等待期间也能释放它，
        //         // 将其保存在字段中（只 cancel Timer 不会让 Completer 完成）。
        _busyRetryDone = retryDone;
        _busyRetryTimer?.cancel();
        _busyRetryTimer = Timer(_busyRetryDelay, () {
          _busyRetryTimer = null;
          // // 只在 Timer 尚未触发的等待期间，保持 [_busyRetryDone]
          //           // 处于「允许被 cancelPending 完成」的状态。Timer 一旦触发
          //           // （重试的 helper 调用即将开始执行的时刻）立即重置为 null。
          //           // 如果这里不清除，在重试的 helper 正在执行（await 中）时若调用
          //           // cancelPending，retryDone 会被提前 complete，导致：
          //           // (1) single-flight 失效（当前往返与取消后新发起的往返并发执行），
          //           // (2) 后续 `.whenComplete()` 再次 complete 同一个 Completer 而抛
          //           //     `Bad state: Future already completed`。
          _busyRetryDone = null;
          if (token != _sessionToken) {
            _log('discarded-cancelled');
            if (!retryDone.isCompleted) retryDone.complete();
            return;
          }
          unawaited(
            _attempt(
              pane: pane,
              status: status,
              identity: identity,
              generation: generation,
              offsets: offsets,
              token: token,
              isBusyRetry: true,
            ).whenComplete(() {
              if (!retryDone.isCompleted) retryDone.complete();
            }),
          );
        });
        // // 在 busy 重试完成前保持该往返「进行中」（single-flight）。
        return retryDone.future;
      }
      _log(e.failure.name);
      return;
    } catch (_) {
      _log('invalid');
      return;
    }

    if (token != _sessionToken) {
      _log('discarded-cancelled');
      return;
    }
    // // 重连 / 切换 pane 丢弃：await 完成后重新核对。
    if (!_isActive()) {
      _log('background-discard');
      return;
    }
    final paneAfter = _currentPane();
    if (paneAfter == null || paneAfter.paneId != pane.paneId) {
      _log('discarded-pane-mismatch');
      return;
    }
    if (_cache.generation != generation) {
      _log('discarded-generation-mismatch');
      return;
    }
    // // 检测未跨 generation 但 identity 变化的重连。
    final identityAfter = _currentSnapshotIdentity();
    if (identityAfter == null || identityAfter.identity != identity) {
      _log('discarded-identity-mismatch');
      return;
    }

    final bodyLines = _bodyLinesFor();
    final bodyFingerprints = List<String?>.generate(
      bodyLines.length,
      (i) => HerdrRowFingerprint.rowFingerprint(bodyLines[i]),
      growable: false,
    );

    var updated = false;
    for (var i = 0; i < result.windows.length; i++) {
      final window = result.windows[i];
      final requestedOffset = offsets[i];
      final aligned = _alignWindow(
        hyperlinks: window.hyperlinks,
        bodyFingerprints: bodyFingerprints,
        windowOffset: window.actualOffset,
      );
      final actualFrameRows = window.hyperlinks.frameHeight;
      _cache.applyWindowResult(
        generation: generation,
        offsetFromBottom: requestedOffset,
        linksByBodyLine: aligned?.linksByBodyLine ?? const {},
        k: aligned?.k,
        // // 无论对齐是否成功，helper 实际使用的 frame 行数都会作为下次
        //         // 窗口计算的参考（为正数时 ScrollbackLinkCache 才接收）。
        frameRows: actualFrameRows,
        truncated: window.hyperlinks.truncated,
      );
      updated = true;
    }
    if (updated) _onUpdated();
  }

  /// 将 [PaneHyperlinks]（单个窗口）转换为对齐所需的输入形式后调用
  /// （与 `herdr_hyperlink_reconciler.dart` 普通显示侧的转换一致，
  /// 只是各窗口的 `windowOffset` 不同）。
  HerdrHyperlinkAlignedLinks? _alignWindow({
    required PaneHyperlinks hyperlinks,
    required List<String?> bodyFingerprints,
    required int windowOffset,
  }) {
    final frameRows = hyperlinks.frameHeight;
    if (bodyFingerprints.isEmpty || frameRows <= 0) return null;

    final frameFingerprints = List<String?>.generate(
      frameRows,
      (r) => hyperlinks.rowFingerprints[r],
      growable: false,
    );
    final frameLinksByRow = <int, List<HerdrHyperlinkRange>>{};
    for (final link in hyperlinks.links) {
      for (final range in link.ranges) {
        (frameLinksByRow[range.row] ??= <HerdrHyperlinkRange>[]).add(
          HerdrHyperlinkRange(
            startCol: range.startCol,
            endCol: range.endCol,
            url: link.url,
          ),
        );
      }
    }

    return resolveHerdrHyperlinkAlignedLinks(
      frameLinksByRow: frameLinksByRow,
      bodyFingerprints: bodyFingerprints,
      frameFingerprints: frameFingerprints,
      frameWidth: hyperlinks.frameWidth,
      windowOffset: windowOffset,
    );
  }

  /// 解析 [_computeOffsets] 的 R（优先级：最近一次 helper 结果实测 frame
  /// 行数（[ScrollbackLinkCache.lastFrameRows]）> [HerdrScrollbackLinkCurrentPane.viewportRows]
  /// > [HerdrScrollbackLinkCurrentPane.rows]）。<= 0 的值视为「未知」跳过，继续看下一个候选
  /// （因为 [viewportRows] 可能传来 <= 0 或 `null`；[rows] 约定恒为正数，由调用方保证）。
  int _resolveWindowRowSpan(HerdrScrollbackLinkCurrentPane pane) {
    final lastFrameRows = _cache.lastFrameRows;
    if (lastFrameRows != null && lastFrameRows > 0) return lastFrameRows;
    final viewportRows = pane.viewportRows;
    if (viewportRows != null && viewportRows > 0) return viewportRows;
    return pane.rows;
  }

  /// 根据当前可见行范围计算最多 [HerdrScrollbackLinkHelperManager.maxWindowCount] 个 `offsetFromBottom`。
  ///
  /// a =（`lineCount` − 1 − `visibleRange.bottom`）+ k_est
  /// （取最近采用的 k，即 [ScrollbackLinkCache.lastK]，没有则为 0）。
  /// R 是调用方（[_runFetch]）通过 [_resolveWindowRowSpan] 解析出的值
  /// （优先级：最近一次 helper 实测 frame 行数 > [HerdrScrollbackLinkCurrentPane.viewportRows]
  /// > [HerdrScrollbackLinkCurrentPane.rows]。之前假设 pane 的 viewport 行数直接等于 helper
  /// frame 行数，但现在 helper 优先使用真实 pty 尺寸，因此 R 跟随实测值）。可见行数（`visibleRange`
  /// 的高度）<= R 时 1 窗、R < 行数 <= 2R 时 2 窗、> 2R 时最多 3 窗（3R 以上也不再加窗）。窗口按 a, a+R, a+2R …
  /// 无缝排列（`ceil(visibleRows / R)` 以 [HerdrScrollbackLinkHelperManager.maxWindowCount] 封顶）。
  /// 不包含超出 `lineCount` 的窗口（快照中不存在的范围）。
  List<int> _computeOffsets({
    required int lineCount,
    required ({int top, int bottom}) visibleRange,
    required int paneRows,
  }) {
    if (lineCount <= 0 || paneRows <= 0) return const [];
    final visibleRows = visibleRange.bottom - visibleRange.top + 1;
    if (visibleRows <= 0) return const [];

    final kEst = _cache.lastK ?? 0;
    final baseOffset = (lineCount - 1 - visibleRange.bottom) + kEst;
    final neededWindows = (visibleRows + paneRows - 1) ~/ paneRows; // ceil
    final windowCount =
        neededWindows < HerdrScrollbackLinkHelperManager.maxWindowCount
        ? neededWindows
        : HerdrScrollbackLinkHelperManager.maxWindowCount;

    final offsets = <int>[];
    for (var i = 0; i < windowCount; i++) {
      final offset = baseOffset + (paneRows * i);
      if (offset < 0 || offset >= lineCount) break;
      offsets.add(offset);
    }
    return offsets;
  }

  /// 仅输出状态分类到 debug log（不输出 socket path、pane 正文）。
  void _log(String state) {
    if (kDebugMode) {
      debugPrint('[herdr-scrollback-link] $state');
    }
  }
}

class _PendingSettle {
  final ({Object? identity, int generation}) snapshotIdentity;
  final int lineCount;
  final ({int top, int bottom}) visibleRange;

  const _PendingSettle({
    required this.snapshotIdentity,
    required this.lineCount,
    required this.visibleRange,
  });
}
