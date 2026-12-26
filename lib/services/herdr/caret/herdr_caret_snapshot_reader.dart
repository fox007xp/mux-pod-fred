// inventory: HERDR-CARET-READER-000
/// herdr 光标位置快照读取服务。
///
/// 通过注入 [HerdrCaretHelperRunner]（部署与执行管理器）提供以下能力：
/// - 默认 TTL 500ms：同一窗格只在间隔到期后才重新执行 helper
/// - timeout 1000ms（既定）
/// - 单飞合并（按窗格粒度，并发请求合并为同一次执行）
/// - epoch 与 adapter 实例一致性校验（在 await 前后对比 [HerdrSnapshotCache]，
///   丢弃因窗格切换、重连或 adapter 替换而过期的旧结果）
/// 等机制。
///
/// 获取失败、环境不支持或结果过期时不抛异常，统一返回 null
/// （尽力获取，绝不阻塞正常的窗格显示与输入）。
///
/// 与正文（PaneFrame）的合成、设置开关判断由 Phase 4 调用方负责，
/// 但通过注入 [enabled]，reader 内部也在结构上保证关闭时绝不触发
/// 任何 helper 执行（防止调用方漏判开关）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../herdr_models.dart';
import '../herdr_snapshot_cache.dart';
import '../herdr_version.dart';
import 'herdr_caret_helper_manager.dart';
import 'herdr_caret_snapshot.dart';

/// 光标位置快照读取抽象接口。
///
/// [HerdrCaretSnapshotReader.read] 在不支持或获取失败时返回 null。
/// 仅在成功时返回非空的 [HerdrCaretSnapshot]。
abstract interface class HerdrCaretSnapshotReader {
  /// 获取 [paneId] 的光标快照（尽力获取）。
  ///
  /// - 开关关闭、环境不支持、失败或结果过期时返回 null。
  /// - 成功后在 TTL 有效期内重复调用直接返回缓存。
  Future<HerdrCaretSnapshot?> read({
    required String paneId,
    required int cols,
    required int rows,
  });
}

/// 注入 [HerdrCaretHelperRunner] 的具体实现。
class HerdrCaretHelperSnapshotReader implements HerdrCaretSnapshotReader {
  /// 常规刷新的 TTL（同一窗格执行 helper 的最小间隔）。
  static const Duration defaultTtl = Duration(milliseconds: 500);

  /// helper 单次执行的超时时间。
  static const Duration defaultTimeout = Duration(milliseconds: 1000);

  final HerdrCaretHelperRunner _runner;
  final HerdrStatus Function() _statusProvider;

  /// 当前缓存引用；界面销毁后（`snapshotCache = null`）返回 null。
  final HerdrSnapshotCache? Function() _cacheProvider;
  final bool Function() _enabled;
  final Duration _ttl;
  final Duration _timeout;
  final DateTime Function() _clock;

  HerdrCaretSnapshot? _cached;
  DateTime? _cachedAt;

  /// 按「窗格 + 世代」维度合并的进行中请求（单飞）。
  final Map<String, Future<HerdrCaretSnapshot?>> _inFlight = {};

  HerdrCaretHelperSnapshotReader({
    required HerdrCaretHelperRunner runner,
    required HerdrStatus Function() statusProvider,
    required HerdrSnapshotCache? Function() cacheProvider,
    required bool Function() enabled,
    Duration ttl = defaultTtl,
    Duration timeout = defaultTimeout,
    DateTime Function()? clock,
  }) : _runner = runner,
       _statusProvider = statusProvider,
       _cacheProvider = cacheProvider,
       _enabled = enabled,
       _ttl = ttl,
       _timeout = timeout,
       _clock = clock ?? DateTime.now;

  /// 已缓存的快照（仅在 TTL 内有效，无有效缓存返回 null）。
  ///
  /// 仅供诊断使用，展示逻辑必须以 [read] 作为唯一入口。
  HerdrCaretSnapshot? get cachedSnapshot => _cached;

  @override
  Future<HerdrCaretSnapshot?> read({
    required String paneId,
    required int cols,
    required int rows,
  }) async {
    // 开关关闭、协议/socket 不支持或帧数据非法时直接跳过不执行。
    if (!_enabled() || cols < 0 || rows < 0) {
      _logState('disabled', paneId);
      return null;
    }

    final HerdrStatus status;
    try {
      status = _statusProvider();
    } catch (_) {
      _logState('unsupported', paneId);
      return null;
    }
    if (!isHerdrCaretProtocolSupported(status.serverProtocol)) {
      _logState('unsupported', paneId);
      return null;
    }
    final apiSocket = status.socket;
    if (apiSocket == null || apiSocket.trim().isEmpty) {
      _logState('unsupported', paneId);
      return null;
    }

    final now = _clock();

    // TTL 内同一窗格优先返回缓存（若已有进行中的拉取请求，
    // 则不等待直接合并到该请求）。
    final cached = _cached;
    if (cached != null &&
        cached.paneId == paneId &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _ttl &&
        !_hasInflight(paneId)) {
      return cached;
    }

    // 执行前先记录当前的 epoch 与 adapter 实例标识。
    final cacheBefore = _cacheProvider();
    if (cacheBefore == null) {
      // 已销毁（界面销毁已把 cache 置为 null），不再执行。
      _logState('disposed', paneId);
      return null;
    }
    final epochBefore = cacheBefore.epoch;

    // 单飞合并（窗格与 epoch 均相同时合并到同一请求）。
    final key = '$paneId|$epochBefore';
    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _fetch(
      status: status,
      paneId: paneId,
      cols: cols,
      rows: rows,
      cacheBefore: cacheBefore,
      epochBefore: epochBefore,
      now: now,
    );
    _inFlight[key] = future;
    future.whenComplete(() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
    return future;
  }

  bool _hasInflight(String paneId) =>
      _inFlight.keys.any((key) => key.startsWith('$paneId|'));

  Future<HerdrCaretSnapshot?> _fetch({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    required HerdrSnapshotCache cacheBefore,
    required int epochBefore,
    required DateTime now,
  }) async {
    try {
      final result = await _runner.run(
        status: status,
        paneId: paneId,
        cols: cols,
        rows: rows,
        timeout: _timeout,
      );

      // 过期检测：检查 await 期间是否发生了窗格切换（epoch 自增）或重连
      // （adapter 被替换、cache 重新生成）。
      final cacheAfter = _cacheProvider();
      if (cacheAfter == null) {
        // await 期间界面已销毁，结果直接丢弃（不抛异常）。
        _logState('disposed', paneId);
        return null;
      }
      if (!identical(cacheAfter, cacheBefore) ||
          cacheAfter.epoch != epochBefore) {
        _logState('stale', paneId); // 结果丢弃
        return null;
      }

      final parsed = HerdrCaretSnapshot.fromHelperJson(
        result.stdout,
        expectedPaneId: paneId,
        capturedAt: _clock(),
      );
      _cached = parsed;
      _cachedAt = parsed.capturedAt;
      return parsed;
    } on HerdrCaretHelperException catch (e) {
      // 失败时不更新缓存（下次 read 会重新尝试拉取）。
      _logState(e.failure.name, paneId);
      return null;
    } on FormatException {
      _logState('invalid', paneId);
      return null;
    } catch (_) {
      _logState('invalid', paneId);
      return null;
    }
  }

  /// 只在 debug 日志输出状态分类（绝不打印 socket 路径或终端画面内容）。
  void _logState(String state, String paneId) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] $state (pane=$paneId)');
    }
  }
}
