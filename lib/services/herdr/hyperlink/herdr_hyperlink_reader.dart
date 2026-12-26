/// herdr 普通显示的超链接读取服务（herdr OSC 8 超链接
/// 实验功能「普通显示的链接读取」）。
///
/// 沿用与 [HerdrCaretHelperSnapshotReader]（caret 读取）同型的模式：
/// - TTL 500ms（默认）：同一 pane 内只在固定间隔后执行 helper
/// - timeout 1000ms（默认）
/// - single-flight（按 pane 合并。并发请求合成一次执行）
/// - epoch / adapter identity 核对（await 前后比较 [HerdrSnapshotCache]，
///   丢弃 pane 切换、重连、adapter 替换导致的 stale 结果）
/// - `statusProvider` 是同步函数，不调用 SSH（假定注入 `HerdrCaretComposer.
///   readStatus`。status 未建立时返回默认值 `HerdrStatus()`，
///   因此不会执行 helper。status 获取本身的重试
///   属于 `HerdrCaretComposer.ensureStatus` 的职责，本 reader 不做。
///   即使 status 获取失败，每次 poll 的 SSH 执行次数仍为 0）
///
/// 获取失败、环境不支持、stale 时不抛异常，返回 null
/// （best-effort。不影响正常的 pane 显示和输入）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../backend/domain/pane_frame_reader.dart' show PaneHyperlinks;
import '../caret/herdr_caret_helper_types.dart';
import '../herdr_models.dart';
import '../herdr_snapshot_cache.dart';
import '../herdr_version.dart';
import 'herdr_hyperlink_helper_manager.dart';

/// 普通显示的超链接读取抽象。
///
/// [HerdrHyperlinkReader.read] 在无法获取的环境和失败时返回 null。
abstract interface class HerdrHyperlinkReader {
  /// 获取 [paneId] 的超链接（best-effort）。
  ///
  /// - 设置关闭 / 环境不支持 / 失败 / stale 时返回 null。
  /// - 成功时，TTL 内再次调用返回缓存。
  Future<PaneHyperlinks?> read({
    required String paneId,
    required int cols,
    required int rows,
  });
}

/// 注入 [HerdrHyperlinkHelperRunner] 的实现。
class HerdrHyperlinkHelperReader implements HerdrHyperlinkReader {
  /// 常规更新的 TTL（同一 pane 内执行 helper 的最小间隔）。
  static const Duration defaultTtl = Duration(milliseconds: 500);

  /// 执行 helper 的超时。
  static const Duration defaultTimeout = Duration(milliseconds: 1000);

  final HerdrHyperlinkHelperRunner _runner;
  final HerdrStatus Function() _statusProvider;

  /// 当前的 cache。页面销毁后（`snapshotCache = null`）返回 null。
  final HerdrSnapshotCache? Function() _cacheProvider;
  final bool Function() _enabled;
  final Duration _ttl;
  final Duration _timeout;
  final DateTime Function() _clock;

  PaneHyperlinks? _cached;
  String? _cachedPaneId;
  DateTime? _cachedAt;

  /// 以 pane+epoch 为单位的 in-flight（single-flight）。
  final Map<String, Future<PaneHyperlinks?>> _inFlight = {};

  HerdrHyperlinkHelperReader({
    required HerdrHyperlinkHelperRunner runner,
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

  /// 已缓存的结果（仅 TTL 内有效。没有则为 null）。诊断用。
  PaneHyperlinks? get cachedHyperlinks => _cached;

  @override
  Future<PaneHyperlinks?> read({
    required String paneId,
    required int cols,
    required int rows,
  }) async {
    // 设置关闭、frame 非法时不执行。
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
    // 即使 status 未建立（默认值）也不调用 SSH
    // （`isHerdrHyperlinkProtocolSupported` 会拒绝默认值的 serverProtocol，
    // 所以在这里就结束了。status 获取本身的重试不做）。
    if (!isHerdrHyperlinkProtocolSupported(status.serverProtocol)) {
      _logState('unsupported', paneId);
      return null;
    }
    final apiSocket = status.socket;
    if (apiSocket == null || apiSocket.trim().isEmpty) {
      _logState('unsupported', paneId);
      return null;
    }

    final now = _clock();

    // TTL 内的同一 pane 返回缓存（若有进行中的 fetch，
    // 不等待直接合流）。
    final cached = _cached;
    if (cached != null &&
        _cachedPaneId == paneId &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _ttl &&
        !_hasInflight(paneId)) {
      return cached;
    }

    // 执行前记录 epoch / adapter identity。
    final cacheBefore = _cacheProvider();
    if (cacheBefore == null) {
      // 已销毁（页面销毁时 cache 已置 null）。不执行。
      _logState('disposed', paneId);
      return null;
    }
    final epochBefore = cacheBefore.epoch;

    // single-flight（pane + epoch 相同时合流）。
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
    );
    _inFlight[key] = future;
    future.whenComplete(() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    });
    return future;
  }

  bool _hasInflight(String paneId) =>
      _inFlight.keys.any((key) => key.startsWith('$paneId|'));

  Future<PaneHyperlinks?> _fetch({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    required HerdrSnapshotCache cacheBefore,
    required int epochBefore,
  }) async {
    try {
      final result = await _runner.run(
        status: status,
        paneId: paneId,
        cols: cols,
        rows: rows,
        timeout: _timeout,
      );

      // stale 检测：核对 await 期间是否发生 pane 切换（epoch++）、重连（adapter
      // 替换 = cache 重新生成）。
      final cacheAfter = _cacheProvider();
      if (cacheAfter == null) {
        // await 期间页面已销毁。丢弃结果（不抛异常）。
        _logState('disposed', paneId);
        return null;
      }
      if (!identical(cacheAfter, cacheBefore) ||
          cacheAfter.epoch != epochBefore) {
        _logState('stale', paneId); // 丢弃结果
        return null;
      }

      _cached = result;
      _cachedPaneId = paneId;
      _cachedAt = _clock();
      return result;
    } on HerdrCaretHelperException catch (e) {
      // 失败不更新缓存（下次 read 时重试）。
      _logState(e.failure.name, paneId);
      return null;
    } catch (_) {
      _logState('invalid', paneId);
      return null;
    }
  }

  /// 只把状态分类输出到 debug log（不输出 socket path 和页面内容）。
  void _logState(String state, String paneId) {
    if (kDebugMode) {
      debugPrint('[herdr-hyperlink] $state (pane=$paneId)');
    }
  }
}
