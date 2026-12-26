// inventory: HERDR-CARET-READER-TEST-000
/// herdr_caret_snapshot_reader.dart 的测试。
///
/// 注入 fake HerdrCaretHelperRunner，验证成功缓存、TTL 控制、
/// timeout/FormatException 转 null、epoch 变化时丢弃过期结果、设置关闭等
/// 验证不支持的协议版本或无 socket 时不会调用 runner。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manager.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot_reader.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_ssh_client.dart';

/// [HerdrCaretHelperRunner] 的 fake，用于记录调用次数、paneId、输出、异常等
/// 支持替换控制挂起时机的测试门控。
class _FakeRunner implements HerdrCaretHelperRunner {
  int calls = 0;
  final List<String> paneIds = [];
  String stdout = _helperJson();
  Object? error;

  /// 设置该门控后 [run] 会等待其完成（用于构造并发执行中的状态）。
  Completer<void>? gate;

  @override
  Future<HerdrCaretHelperRunResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    Duration? timeout,
  }) async {
    calls++;
    paneIds.add(paneId);
    final g = gate;
    if (g != null) await g.future;
    final e = error;
    if (e != null) throw e;
    return HerdrCaretHelperRunResult(stdout: stdout, remotePath: '/x/helper');
  }
}

/// 只返回 snapshot 的最小 adapter（用于累加 epoch）。
class _MinimalAdapter extends HerdrAdapter {
  _MinimalAdapter() : super(FakeSshClient());

  @override
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async =>
      const HerdrSnapshot(protocol: 17, version: 'test');
}

String _helperJson({String paneId = 'w1:p1'}) =>
    '{"cursor":{"x":3,"y":5,"visible":true,"shape":0},'
    '"frameWidth":80,"frameHeight":24,"protocolVersion":17,'
    '"paneId":"$paneId"}';

class _ReaderEnv {
  _ReaderEnv() {
    cache = HerdrSnapshotCache(() => _adapter, clock: () => now);
    reader = HerdrCaretHelperSnapshotReader(
      runner: runner,
      statusProvider: () => status,
      cacheProvider: () => disposed ? null : cache,
      enabled: () => enabled,
      clock: () => now,
    );
  }

  final _FakeRunner runner = _FakeRunner();
  final _adapter = _MinimalAdapter();
  late HerdrSnapshotCache cache;
  late final HerdrCaretHelperSnapshotReader reader;

  HerdrStatus status = const HerdrStatus(
    serverProtocol: 17,
    socket: '/tmp/herdr.sock',
  );
  bool enabled = true;

  /// 在标志为 true 期间 cacheProvider 处于销毁后的状态（snapshotCache = null）。
  bool disposed = false;
  DateTime now = DateTime(2026, 1, 1, 12, 0, 0);
}

void main() {
  group('成功缓存 / TTL', () {
    test('成功时返回 snapshot，TTL 内重复读取不调用 runner', () async {
      final env = _ReaderEnv();
      final s1 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s1, isNotNull);
      expect(s1!.paneId, 'w1:p1');
      expect(s1.x, 3);
      expect(s1.y, 5);
      expect(s1.visible, isTrue);
      expect(s1.protocolVersion, 17);
      expect(env.runner.calls, 1);

      env.now = env.now.add(const Duration(milliseconds: 100));
      final s2 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s2, isNotNull);
      expect(env.runner.calls, 1); // TTL 内命中缓存
      expect(env.reader.cachedSnapshot, isNotNull);
    });

    test('超过 TTL 后会再次调用 runner', () async {
      final env = _ReaderEnv();
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);

      env.now = env.now.add(const Duration(milliseconds: 600));
      final s2 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s2, isNotNull);
      expect(env.runner.calls, 2);
    });

    test('同一 pane 的并发请求通过 single-flight 合并为 1 次执行', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final f1 = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      final f2 = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);
      gate.complete();
      final r1 = await f1;
      final r2 = await f2;
      expect(r1, isNotNull);
      expect(r2, isNotNull);
      expect(env.runner.calls, 1);
    });

    test('不同 pane 不合并而分别执行', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final f1 = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      final f2 = env.reader.read(paneId: 'w1:p2', cols: 80, rows: 24);
      expect(env.runner.calls, 2);
      expect(env.runner.paneIds, ['w1:p1', 'w1:p2']);
      gate.complete();
      await f1;
      await f2;
      expect(env.runner.calls, 2);
    });
  });

  group('失败时返回 null', () {
    test('timeout 异常返回 null 且不缓存', () async {
      final env = _ReaderEnv();
      env.runner.error = HerdrCaretHelperException(
        HerdrCaretHelperFailure.timeout,
        'timed out',
      );
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.reader.cachedSnapshot, isNull);
      expect(env.runner.calls, 1);
    });

    test('FormatException（损坏的 JSON）返回 null', () async {
      final env = _ReaderEnv();
      env.runner.stdout = 'not json';
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.reader.cachedSnapshot, isNull);
    });

    test('helper 输出的 paneId 不匹配返回 null（丢弃过期结果的最终防线）', () async {
      final env = _ReaderEnv();
      env.runner.stdout = _helperJson(paneId: 'w1:p2');
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.reader.cachedSnapshot, isNull);
    });
  });

  group('epoch / stale 破棄', () {
    test('await 期间 cache epoch 增长时丢弃 in-flight 结果（相当于切换 pane）', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1); // 任务已经开始执行

      // 相当于切换 pane：同一 cache 强制重取 → epoch 0 → 1
      await env.cache.get(force: true);
      expect(env.cache.epoch, 1);

      gate.complete();
      final s = await future;
      expect(s, isNull); // 丢弃过期结果
      expect(env.reader.cachedSnapshot, isNull);
    });

    test('await 期间 cache 实例被替换时丢弃 in-flight 结果（相当于重连）', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);

      // 相当于替换 adapter（SSH 重连）：连同缓存一起重建
      env.cache = HerdrSnapshotCache(
        () => _MinimalAdapter(),
        clock: () => env.now,
      );

      gate.complete();
      final s = await future;
      expect(s, isNull);
      expect(env.reader.cachedSnapshot, isNull);
    });
  });

  group('销毁后的处理（snapshotCache 变为 null 之后）', () {
    /// 收集 debugPrint 输出并返回（结束时恢复原样）。
    Future<List<String>> captureLogs(Future<void> Function() body) async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      try {
        await body();
      } finally {
        debugPrint = original;
      }
      return logs;
    }

    test('in-flight 中 cache 被销毁且 run 正常返回时返回 null，不记录 invalid', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      HerdrCaretSnapshot? result;
      final logs = await captureLogs(() async {
        final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
        expect(env.runner.calls, 1);
        env.disposed = true; // 画面破棄: snapshotCache = null
        gate.complete();
        result = await future;
      });
      expect(result, isNull);
      expect(env.reader.cachedSnapshot, isNull);
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
      expect(
        logs.where((l) => l.contains('[herdr-caret] disposed')),
        hasLength(1),
      );
    });

    test('已销毁（相当于 cacheProvider 为 null）时不调用 runner 而返回 null', () async {
      final env = _ReaderEnv();
      env.disposed = true;
      HerdrCaretSnapshot? result;
      final logs = await captureLogs(() async {
        result = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      });
      expect(result, isNull);
      expect(env.runner.calls, 0);
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
    });

    test('销毁后 run 抛 HerdrCaretHelperException 时仍照常记录分类日志', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      env.runner.error = HerdrCaretHelperException(
        HerdrCaretHelperFailure.timeout,
        'timed out',
      );
      HerdrCaretSnapshot? result;
      final logs = await captureLogs(() async {
        final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
        env.disposed = true;
        gate.complete();
        result = await future;
      });
      expect(result, isNull);
      expect(
        logs.where((l) => l.contains('[herdr-caret] timeout')),
        hasLength(1),
      );
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
    });

    test('销毁后完成时也会移除 _inFlight，可以再次 read', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      env.disposed = true;
      gate.complete();
      expect(await future, isNull);
      await Future<void>.delayed(Duration.zero); // 等待 whenComplete 清理完成

      env.disposed = false;
      env.runner.gate = null;
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNotNull);
      expect(env.runner.calls, 2); // 不合并到已有请求而单独新发起执行
    });
  });

  group('不执行的条件', () {
    test('设置 OFF 时不调用 runner', () async {
      final env = _ReaderEnv()..enabled = false;
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.runner.calls, 0);
    });

    test('protocol 18 时不调用 runner', () async {
      final env = _ReaderEnv();
      env.status = const HerdrStatus(
        serverProtocol: 18,
        socket: '/tmp/herdr.sock',
      );
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.runner.calls, 0);
    });

    test('没有 socket 时不调用 runner', () async {
      final env = _ReaderEnv();
      env.status = const HerdrStatus(serverProtocol: 17);
      final s = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.runner.calls, 0);
    });

    test('即使 statusProvider 抛异常也不调用 runner', () async {
      final env = _ReaderEnv();
      final throwingReader = HerdrCaretHelperSnapshotReader(
        runner: env.runner,
        statusProvider: () => throw StateError('no status'),
        cacheProvider: () => env.cache,
        enabled: () => true,
      );
      final s = await throwingReader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(s, isNull);
      expect(env.runner.calls, 0);
    });
  });
}
