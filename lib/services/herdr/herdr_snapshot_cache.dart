// inventory: HERDR-CACHE-000
/// herdr 快照缓存（决策层，纯 Dart 实现，内部管理 epoch）。
///
/// 从结构上保证 `get()` 是读取快照的**唯一收口点**（chokepoint）
/// （A5 / A3改 / L0-b-05）。除 TTL 5 秒 + single-flight + forceFresh 外，
/// 还通过 `identical` 检测适配器替换（重连、重建 SSH client），自动重新拉取并令 epoch++。
/// （接上句）。
///
/// - **epoch 递增（自动、由缓存内部维护）**：
/// 1. `get()` 中 `identical(_adapterProvider(), _snapshotAdapter)` 返回 false
/// （适配器被替换）→ 自动重取并 epoch++
/// 2. `get(force: true)`（A2 升级重取路径）→ 强制重取并 epoch++
/// ※ TTL 过期触发的普通重取不递增 epoch（目标未改变）。
/// - 不在界面层另设世代计数器辅助类（从结构上杜绝漏调用、漏递增）。
/// （同上）。
/// - 界面层（A3改、epoch 比对）使用公开的 [epoch] 与当前显示窗格 ID
/// （`_TargetSource.currentPaneId`）做一致性比对。递增只发生在缓存内部，界面层不自行递增。
/// （接上句）。
library;

import 'herdr_adapter.dart';
import 'herdr_models.dart';

// inventory: HERDR-CACHE-001
/// herdr 快照缓存。
///
/// [adapterProvider] 是「返回当前适配器的函数」。重连导致
/// [HerdrAdapter] 实例被重建时，`identical` 比较结果为 false，触发自动重取。
/// TTL 与时钟源支持注入（便于测试）。
class HerdrSnapshotCache {
  final HerdrAdapter Function() _adapterProvider;
  final Duration _ttl;
  final DateTime Function() _clock;

  HerdrSnapshot? _snapshot;
  HerdrAdapter? _snapshotAdapter;
  DateTime? _snapshotAt;
  int _epoch = 0;
  Future<HerdrSnapshot>? _inFlight;

  /// [adapterProvider]：返回当前 [HerdrAdapter] 的函数。
  /// [ttl]：缓存有效期（默认 5 秒）。
  /// [clock]：时钟源（默认 [DateTime.now]，测试中可注入）。
  HerdrSnapshotCache(
    this._adapterProvider, {
    Duration ttl = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _ttl = ttl,
       _clock = clock ?? DateTime.now;

  /// 快照的世代号（适配器替换或强制重取时递增）。
  ///
  /// 递增只在 [get] 内部（强制重取或适配器替换）发生，界面层无法修改，
  /// 用于 epoch 比对时作为比对的键。
  int get epoch => _epoch;

  /// 当前是否持有缓存快照。
  bool get hasSnapshot => _snapshot != null;

  /// 当前缓存的快照（无则返回 null）。
  ///
  /// 读取收口点仅为 [get]；本 getter 不参与 TTL/epoch，仅供诊断查看，
  /// 请勿在展示逻辑中使用。
  HerdrSnapshot? get cachedSnapshot => _snapshot;

  /// 产出当前缓存快照的适配器实例。
  ///
  /// 仅供诊断使用（适配器替换的 `identical` 检测在 [get] 内部完成）。
  HerdrAdapter? get cachedAdapter => _snapshotAdapter;

  /// 获取快照（唯一的读取收口点）。
  ///
  /// - 在 TTL 有效期内且未指定 force 时返回缓存（epoch 不变）。
  /// - [force] 为 true 时强制重取并令 epoch++（A2 重解析路径）。
  /// - 适配器若已被替换则自动重取并令 epoch++。
  /// - TTL 过期的普通重取不递增 epoch（显示目标未变）。
  /// - 并发调用通过 single-flight 合并为一次 CLI 执行。
  /// 但当 [joinInflight] 为 false 时，**不并入**正在进行的拉取，而是等它完成后
  /// 必定发起一次全新的拉取（Codex B2 的同步契约：确保拿到在发送 window-change
  /// 之后开始的快照数据，用于隐藏 TUI resize 的收敛判定）。
  ///
  /// 失败时抛异常（原样向上传递 [HerdrAdapter.snapshot] 的异常）。
  Future<HerdrSnapshot> get({
    bool force = false,
    bool joinInflight = true,
  }) async {
    final adapter = _adapterProvider();

    // 适配器替换检测（重连、重建 SSH client）→ 使缓存失效。
    // epoch 递增仅在 fetch 路径因 force 或适配器替换触发时执行。
    final adapterChanged =
        _snapshot != null && !identical(adapter, _snapshotAdapter);
    if (adapterChanged) {
      _snapshot = null;
      _snapshotAdapter = null;
      _snapshotAt = null;
    }

    // TTL 内直接返回缓存（force 忽略 TTL 强制重取）。
    if (!force && _snapshot != null && _snapshotAt != null) {
      final age = _clock().difference(_snapshotAt!);
      if (age < _ttl) return _snapshot!;
    }

    // single-flight：已有进行中的拉取则共享（joinInflight: false 时不并入）。
    final inFlight = _inFlight;
    if (inFlight != null && joinInflight) return inFlight;
    if (inFlight != null) {
      // 等待正在进行的拉取完成后再发起新拉取（不返回过期结果）。
      try {
        await inFlight;
      } catch (_) {
        // 忽略上一次拉取失败的结果，直接发起新拉取。
      }
    }

    final bumpEpoch = force || adapterChanged;
    final future = _fetch(adapter, bumpEpoch: bumpEpoch);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight, future)) _inFlight = null;
    }
  }

  /// 使缓存失效（如发生 server-down 时，A2）。
  ///
  /// 下次调用 [get] 时会重新拉取。不递增 epoch（失效不属于显示目标切换）；
  /// 连接与切换路径会通过 [get] 侧的 force 或适配器检测机制递增 epoch。
  /// （接上句）。
  void invalidate() {
    _snapshot = null;
    _snapshotAdapter = null;
    _snapshotAt = null;
  }

  Future<HerdrSnapshot> _fetch(
    HerdrAdapter adapter, {
    required bool bumpEpoch,
  }) async {
    final snapshot = await adapter.snapshot();
    _snapshot = snapshot;
    _snapshotAdapter = adapter;
    _snapshotAt = _clock();
    if (bumpEpoch) _epoch++;
    return snapshot;
  }
}
