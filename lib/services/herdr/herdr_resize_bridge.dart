import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ssh/ssh_client.dart';
import 'herdr_models.dart';
import 'herdr_snapshot_cache.dart';

/// 用于实现 herdr 整个终端 resize 的 hidden TUI 常驻桥。
///
/// 方式:
/// - **lazy start**：首次 Resize 操作时（[resize] / [ensureStarted]）才启动 hidden
///   TUI，并且只在 SSH 连接期间常驻（连接时不启动，Codex 方针：
///   不擅自覆盖其他客户端的尺寸）。
/// - 启动：用带 PTY 的 direct exec（[SshClient.startManagedPty]）拉起 herdr App TUI。
///   Hello（即 PTY 尺寸）按「当前 daemon 尺寸」设置，避免覆盖
///   （用户决定：按 **PTY 请求尺寸**实现，不考虑 herdr 的显示设置）。
/// - resize: [ManagedPtyProcess.resize]（SSH window-change）→ SIGWINCH → TUI →
///   `ClientMessage::Resize` → 用 fresh snapshot 确认收敛。
/// - **收敛判定**：基于默认显示设置下的实测换算式
///   （`area.width = cols - 26` / `area.height = rows - 1`，herdr 0.7.5/0.8.0 实测
///   确认，侧边栏 26 列、tab 行 1 行）。5 秒内以 100ms 间隔轮询 fresh snapshot，
///   不收敛则 **fail closed**（resize 不可 + 提示）。
///   首次轮询可能在发送后 30ms 内观测到旧尺寸，因此不立即判失败
///   （daemon 应用延迟 30~150ms，用户决定）。
/// - TUI 单独退出：检测到 [ManagedPtyProcess.done] → 只重启有限次数（**除首次外 3 次**），
///   SSH 连接本身保持。[reset]（intentional close）不
///   消耗重启次数。
/// - 重复 start / reset / restart / resize 通过 single-flight + 世代管理串行化
///   （Codex B3）。
///
/// 持有当前 PTY 请求尺寸（供对话框初始值使用，避免 Codex B1 的自我缩小 bug：
/// 不每次从 layout.area 反推）。仅在未启动、未 resize 时，才从 fresh
/// snapshot 中当前 tab 的 area 按换算式反推估算。
class HerdrResizeBridge {
  HerdrResizeBridge({
    required this.client,
    required this.cache,
    required this.executablePath,
    required this.tabIdProvider,
    Duration? convergeTimeout,
    Duration? convergePollInterval,
  }) : convergeTimeout = convergeTimeout ?? defaultConvergeTimeout,
       convergePollInterval =
           convergePollInterval ?? defaultConvergePollInterval;

  /// 实测确认的 chrome 尺寸（herdr 默认显示设置，0.7.5/0.8.0 一致）：
  /// 侧边栏 26 列、tab 行 1 行。
  static const int chromeCols = 26;
  static const int chromeRows = 1;

  /// 除首次启动外，非预期退出的重启上限。
  static const int maxRestarts = 3;

  /// 收敛确认的超时 / 轮询间隔（生产默认值）。
  ///
  /// 考虑到 herdr TUI 的 100ms 周期 resize 轮询与 daemon 应用延迟（30~150ms，
  /// 实测），5 秒内以 100ms 间隔确认收敛（用户决定）。
  static const Duration defaultConvergeTimeout = Duration(seconds: 5);
  static const Duration defaultConvergePollInterval = Duration(
    milliseconds: 100,
  );

  /// 收敛确认的超时 / 轮询间隔（测试可缩短）。
  final Duration convergeTimeout;
  final Duration convergePollInterval;

  final SshClient client;
  final HerdrSnapshotCache cache;

  /// herdr 可执行文件路径（已做 POSIX shell quote，批准条件 7）。
  final String executablePath;

  /// 返回当前显示中的 tab ID（供收敛判定选择 layout）。
  final String? Function()? tabIdProvider;

  _BridgeState _state = _BridgeState.idle;
  ManagedPtyProcess? _process;
  StreamSubscription<void>? _doneSub;
  int _restartCount = 0;
  int _generation = 0;
  bool _starting = false;
  ({int cols, int rows})? _pendingResize;
  int? _currentPtyCols;
  int? _currentPtyRows;

  /// 桥的当前状态（测试用、诊断用）。
  @visibleForTesting
  String get stateForTesting => _state.name;

  /// 当前 PTY 请求尺寸（供对话框初始值使用）。
  ///
  /// resize 成功后保持最后一次请求的尺寸（避免 Codex B1 的自我缩小 bug）。
  /// 未启动、未 resize 时，从 fresh snapshot 中当前 tab 的 area
  /// 按换算式反推估算（仅首次，无法估算时用 80x24）。
  Future<({int cols, int rows})> currentPtySize() async {
    if (_currentPtyCols != null && _currentPtyRows != null) {
      return (cols: _currentPtyCols!, rows: _currentPtyRows!);
    }
    try {
      final snapshot = await cache.get(force: true);
      final area = _areaForTab(snapshot);
      if (area != null && area.width > 0 && area.height > 0) {
        return (cols: area.width + chromeCols, rows: area.height + chromeRows);
      }
    } catch (_) {}
    return (cols: 80, rows: 24);
  }

  /// 确保 hidden TUI 已启动（lazy start、single-flight）。
  ///
  /// 成功 = session 创建 + 两条 stream 监视安装完成（不等待进程结束）。
  /// 启动失败（executablePath 非法、连接断开等）返回 false（state 为 failed）。
  Future<bool> ensureStarted() async {
    if (_state == _BridgeState.ready && _process != null) return true;
    if (_starting) return false;
    _starting = true;
    try {
      final current = await currentPtySize();
      final process = await client.startManagedPty(
        executablePath,
        cols: current.cols,
        rows: current.rows,
      );
      _process = process;
      _doneSub = process.done.listen((_) => _onProcessDone());
      _generation++;
      _state = _BridgeState.ready;
      _currentPtyCols = current.cols;
      _currentPtyRows = current.rows;
      return true;
    } catch (_) {
      _state = _BridgeState.failed;
      return false;
    } finally {
      _starting = false;
    }
  }

  /// 把 PTY 请求尺寸改为 [cols] x [rows]，并用 fresh snapshot 确认收敛。
  ///
  /// 收敛确认与基于默认显示设置下实测换算式（[chromeCols] / [chromeRows]）
  /// 的期望值逐项比较 width/height。在 [convergeTimeout] 时间内
  /// 按 [convergePollInterval] 间隔轮询，不收敛则返回 false（resize 不可）。
  /// 0 列 0 行、扣掉 chrome 后小于等于 0 也一律拒绝。
  Future<bool> resize(int cols, int rows) async {
    if (cols <= chromeCols || rows <= chromeRows) return false;
    _pendingResize = (cols: cols, rows: rows);
    final ok = await ensureStarted();
    if (!ok || _process == null) return false;
    final gen = _generation;
    try {
      _process!.resize(cols, rows);
      _currentPtyCols = cols;
      _currentPtyRows = rows;
    } catch (_) {
      return false;
    }
    return _waitForConvergence(cols, rows, gen);
  }

  /// 重置桥（重连时、intentional close）。
  ///
  /// 结束 hidden TUI，state 回到 idle。不消耗重启次数
  /// （批准条件 5）。因为会推进世代，旧的 done callback 会被忽略。
  Future<void> reset() async {
    _generation++;
    _state = _BridgeState.stopping;
    _pendingResize = null;
    final process = _process;
    _process = null;
    final doneSub = _doneSub;
    _doneSub = null;
    await doneSub?.cancel();
    if (process != null) {
      await process.close();
    }
    _restartCount = 0;
    _state = _BridgeState.idle;
  }

  /// TUI 单独退出的检测（来自批准条件 10 的 done 监视回调）。
  ///
  /// - intentional close（[reset] 期间）忽略（不消耗重启次数）
  /// - 世代不一致（reset 之后的旧 callback）忽略
  /// - 在限定次数（除首次外 3 次）内则回到 idle 并允许重启，
  ///   重启后把最新请求尺寸再应用一次（批准条件 6）
  /// - 超出次数则 failed（resize 不可，SSH 连接保持）
  void _onProcessDone() {
    final expectedGen = _generation;
    // 世代检查：忽略 reset 之后的旧 done callback（批准条件：用 generation
    // 排除 reset 与旧 done callback 的竞争）。
    if (_state == _BridgeState.stopping) return;
    _process = null;
    final doneSub = _doneSub;
    _doneSub = null;
    unawaited(doneSub?.cancel());
    if (_restartCount < maxRestarts) {
      _restartCount++;
      _state = _BridgeState.idle;
      final pending = _pendingResize;
      if (pending != null) {
        unawaited(_restartAndReapply(pending, expectedGen));
      }
    } else {
      _state = _BridgeState.failed;
    }
  }

  /// 重启后把最新请求尺寸再应用一次（批准条件 6）。
  ///
  /// [gen] 是 [_onProcessDone] 时的世代。重启（[ensureStarted]）会推进 1 个世代，
  /// 只有 `gen + 1` 与当前世代一致时才重新应用。
  /// 其他情况（插入了别的重启 / [reset]）一律丢弃。
  Future<void> _restartAndReapply(
    ({int cols, int rows}) pending,
    int gen,
  ) async {
    final ok = await ensureStarted();
    if (!ok || _process == null) return;
    if (gen + 1 != _generation) return;
    try {
      _process!.resize(pending.cols, pending.rows);
      _currentPtyCols = pending.cols;
      _currentPtyRows = pending.rows;
      await _waitForConvergence(pending.cols, pending.rows, gen + 1);
    } catch (_) {}
  }

  /// 用 fresh snapshot（force + joinInflight:false = 保证在 window-change 发送之后才
  /// 开始的 fetch，Codex B2），按 [convergePollInterval] 间隔轮询当前 tab 的
  /// layout.area 是否收敛到期望值，到 [convergeTimeout] 仍未收敛
  /// 则返回 false。
  ///
  /// 首次轮询可能在 window-change 发送后 30ms 内观测到旧尺寸的 snapshot
  /// （herdr daemon 应用延迟 30~150ms，实测），因此不立即判失败。
  /// 持续轮询 5 秒，收敛返回 true，不收敛返回 false（fail closed）。
  Future<bool> _waitForConvergence(int cols, int rows, int gen) async {
    final deadline = DateTime.now().add(convergeTimeout);
    var pollCount = 0;
    HerdrRect? lastArea;
    while (DateTime.now().isBefore(deadline)) {
      if (gen != _generation) {
        // reset / 世代推进打断：不等待超时，立即失败（安全阀）。
        return false;
      }
      try {
        final snapshot = await cache.get(force: true, joinInflight: false);
        final area = _areaForTab(snapshot);
        if (area != null) {
          lastArea = area;
          if (_matchesRequestedArea(area, cols, rows)) return true;
        }
      } catch (_) {}
      pollCount++;
      await Future<void>.delayed(convergePollInterval);
    }
    // 区分超时原因：世代不一致已在循环内立即 return。
    // 走到这里说明「在 convergeTimeout 内轮询仍未收敛到期望值」
    // （非默认显示设置，或 snapshot 未送达）。
    debugPrint(
      '[ResizeDebug] waitForConvergence: TIMEOUT after '
      '${convergeTimeout.inMilliseconds}ms (polls=$pollCount '
      'lastArea=${lastArea == null ? 'null' : '${lastArea.width}x${lastArea.height}'}) '
      '-> false',
    );
    return false;
  }

  /// 基于实测换算式（默认显示设置，herdr 0.7.5/0.8.0 实测确认）的
  /// 收敛判定。width / height 逐项显式比较（HerdrRect 未实现 ==）。
  @visibleForTesting
  bool matchesRequestedArea(HerdrRect area, int cols, int rows) =>
      _matchesRequestedArea(area, cols, rows);

  bool _matchesRequestedArea(HerdrRect area, int cols, int rows) {
    final expectedWidth = cols - chromeCols;
    final expectedHeight = rows - chromeRows;
    return area.width == expectedWidth && area.height == expectedHeight;
  }

  /// 返回 snapshot 中当前 tab（[tabIdProvider]）的 layout.area。
  ///
  /// 当前 tab 没有 layout 时返回首个 layout 的 area（同一 PTY，所有 tab 取值相同）。
  /// 所有 layout 都缺失（空）时返回 null。
  HerdrRect? _areaForTab(HerdrSnapshot snapshot) {
    if (snapshot.layouts.isEmpty) return null;
    final tabId = tabIdProvider?.call();
    if (tabId != null) {
      for (final layout in snapshot.layouts) {
        if (layout.tabId == tabId) return layout.area;
      }
    }
    return snapshot.layouts.first.area;
  }
}

/// 桥的生命周期状态。
enum _BridgeState {
  /// 未启动（lazy start 之前或 [reset] 之后）。
  idle,

  /// hidden TUI 已启动（可 resize）。
  ready,

  /// 启动失败或重启次数超限（resize 不可，SSH 连接保持）。
  failed,

  /// [reset] 期间的 intentional close。
  stopping,
}
