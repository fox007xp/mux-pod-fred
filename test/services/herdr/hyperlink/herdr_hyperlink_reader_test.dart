/// herdr_hyperlink_reader.dart 的测试（herdr OSC 8 超链接实验功能）。
///
/// 注入 fake HerdrHyperlinkHelperRunner，验证成功缓存、TTL 控制、
/// single-flight 合并、失败返回 null、epoch 变化时丢弃过期结果、设置
/// 关闭或协议/socket 不支持、status 未就绪时不调用 runner
///（保持每次轮询额外 SSH 执行次数与现有 caret 一样为 0）。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_types.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_helper_manager.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_ssh_client.dart';

/// [HerdrHyperlinkHelperRunner] 的 fake，支持替换调用次数记录、paneId、结果、异常与等待闸门。
class _FakeRunner implements HerdrHyperlinkHelperRunner {
  int calls = 0;
  final List<String> paneIds = [];
  PaneHyperlinks result = _hyperlinks();
  Object? error;

  /// 设置后 [run] 会等待该 future 完成（用于构造 in-flight 挂起状态）。
  Completer<void>? gate;

  @override
  Future<PaneHyperlinks> run({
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
    return result;
  }
}

/// 只返回快照的最小 adapter（用于触发 epoch 递增）。
class _MinimalAdapter extends HerdrAdapter {
  _MinimalAdapter() : super(FakeSshClient());

  @override
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async =>
      const HerdrSnapshot(protocol: 17, version: 'test');
}

PaneHyperlinks _hyperlinks({int frameWidth = 80, int frameHeight = 24}) =>
    PaneHyperlinks(
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      links: const [
        PaneHyperlink(
          url: 'https://example.com/',
          ranges: [PaneHyperlinkRange(row: 3, startCol: 10, endCol: 24)],
        ),
      ],
      rowFingerprints: const {3: '9f1c000000000000'},
    );

class _ReaderEnv {
  _ReaderEnv() {
    cache = HerdrSnapshotCache(() => _adapter, clock: () => now);
    reader = HerdrHyperlinkHelperReader(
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
  late final HerdrHyperlinkHelperReader reader;

  HerdrStatus status = const HerdrStatus(
    serverProtocol: 17,
    socket: '/tmp/herdr.sock',
  );
  bool enabled = true;

  /// 为 true 期间 cacheProvider 返回 null（相当于界面销毁后 `_snapshotCache = null`）。
  bool disposed = false;
  DateTime now = DateTime(2026, 1, 1, 12, 0, 0);
}

void main() {
  group('成功缓存与 TTL', () {
    test('成功时返回 PaneHyperlinks，TTL 内再次读取不调用 runner', () async {
      final env = _ReaderEnv();
      final r1 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r1, isNotNull);
      expect(r1!.frameWidth, 80);
      expect(r1.links, hasLength(1));
      expect(env.runner.calls, 1);

      env.now = env.now.add(const Duration(milliseconds: 100));
      final r2 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r2, isNotNull);
      expect(env.runner.calls, 1); // TTL 内走缓存
      expect(env.reader.cachedHyperlinks, isNotNull);
    });

    test('超过 TTL 后会再次调用 runner', () async {
      final env = _ReaderEnv();
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);

      env.now = env.now.add(const Duration(milliseconds: 600));
      final r2 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r2, isNotNull);
      expect(env.runner.calls, 2);
    });

    test('同一窗格的并发请求通过 single-flight 合并为一次执行', () async {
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

    test('不同窗格的请求不合并而是各自执行', () async {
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

    test('即使在 TTL 内，访问不同窗格也会调用 runner（不复用缓存，'
        '_cachedPaneId 照合）', () async {
      final env = _ReaderEnv();
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);

      env.now = env.now.add(const Duration(milliseconds: 100)); // TTL 内
      final r2 = await env.reader.read(paneId: 'w1:p2', cols: 80, rows: 24);
      expect(r2, isNotNull);
      expect(env.runner.calls, 2); // 不复用 pane1 的缓存
      expect(env.runner.paneIds, ['w1:p1', 'w1:p2']);
    });
  });

  group('失败时返回 null', () {
    test('超时异常返回 null 且不写缓存', () async {
      final env = _ReaderEnv();
      env.runner.error = HerdrCaretHelperException(
        HerdrCaretHelperFailure.timeout,
        'timed out',
      );
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.reader.cachedHyperlinks, isNull);
      expect(env.runner.calls, 1);
    });

    test('不支持的协议（unsupportedProtocol）返回 null', () async {
      final env = _ReaderEnv();
      env.runner.error = HerdrCaretHelperException(
        HerdrCaretHelperFailure.unsupportedProtocol,
        'unsupported',
      );
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.reader.cachedHyperlinks, isNull);
    });

    test('其它异常也返回 null', () async {
      final env = _ReaderEnv();
      env.runner.error = StateError('boom');
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.reader.cachedHyperlinks, isNull);
    });
  });

  group('epoch 过期结果丢弃（普通显示的错位抑制规则）', () {
    test('await 期间 cache epoch 递增则丢弃本次挂起请求的结果（相当于切换窗格）', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1); // 已经发起了执行

      // 模拟切换窗格：同一 cache 强制重新拉取 → epoch 0 → 1
      await env.cache.get(force: true);
      expect(env.cache.epoch, 1);

      gate.complete();
      final r = await future;
      expect(r, isNull); // 过期结果被丢弃
      expect(env.reader.cachedHyperlinks, isNull);
    });

    test('await 期间 cache 实例被替换则丢弃挂起结果（相当于重连）', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 1);

      // 模拟替换 adapter（SSH 重连）：连缓存一起重建
      env.cache = HerdrSnapshotCache(
        () => _MinimalAdapter(),
        clock: () => env.now,
      );

      gate.complete();
      final r = await future;
      expect(r, isNull);
      expect(env.reader.cachedHyperlinks, isNull);
    });
  });

  group('销毁后的处理（snapshotCache 变为 null 之后）', () {
    /// 收集 debugPrint 的输出并返回（测试结束时恢复原样）。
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

    test('in-flight 期间 cache 被销毁但 run 正常返回时返回 null 且不记录 invalid', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      PaneHyperlinks? result = _hyperlinks();
      final logs = await captureLogs(() async {
        final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
        expect(env.runner.calls, 1);
        env.disposed = true; // 画面破棄: snapshotCache = null
        gate.complete();
        result = await future;
      });
      expect(result, isNull);
      expect(env.reader.cachedHyperlinks, isNull);
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
      expect(
        logs.where((l) => l.contains('[herdr-hyperlink] disposed')),
        hasLength(1),
      );
    });

    test('已销毁状态（cacheProvider 为 null）下不调用 runner 直接返回 null', () async {
      final env = _ReaderEnv();
      env.disposed = true;
      PaneHyperlinks? result = _hyperlinks();
      final logs = await captureLogs(() async {
        result = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      });
      expect(result, isNull);
      expect(env.runner.calls, 0);
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
    });

    test('销毁后 run 抛出 HerdrCaretHelperException 时仍照旧记录分类日志', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      env.runner.error = HerdrCaretHelperException(
        HerdrCaretHelperFailure.timeout,
        'timed out',
      );
      PaneHyperlinks? result = _hyperlinks();
      final logs = await captureLogs(() async {
        final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
        env.disposed = true;
        gate.complete();
        result = await future;
      });
      expect(result, isNull);
      expect(
        logs.where((l) => l.contains('[herdr-hyperlink] timeout')),
        hasLength(1),
      );
      expect(logs.where((l) => l.contains('invalid')), isEmpty);
    });

    test('销毁后才完成的请求也会清理 _inFlight，之后可以再次 read', () async {
      final env = _ReaderEnv();
      final gate = Completer<void>();
      env.runner.gate = gate;
      final future = env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      env.disposed = true;
      gate.complete();
      expect(await future, isNull);
      await Future<void>.delayed(Duration.zero); // 等待 whenComplete 移除回调

      env.disposed = false;
      env.runner.gate = null;
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNotNull);
      expect(env.runner.calls, 2); // 不合并而是新执行一次
    });
  });

  group('不执行请求的条件（设置关闭时 SSH 为 0 次，status 未就绪也是 0 次）', () {
    test('设置关闭时不调用 runner', () async {
      final env = _ReaderEnv()..enabled = false;
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.runner.calls, 0);
    });

    test('协议 18（不支持）时不调用 runner', () async {
      final env = _ReaderEnv();
      env.status = const HerdrStatus(
        serverProtocol: 18,
        socket: '/tmp/herdr.sock',
      );
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.runner.calls, 0);
    });

    test('没有 socket 时不调用 runner', () async {
      final env = _ReaderEnv();
      env.status = const HerdrStatus(serverProtocol: 17);
      final r = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.runner.calls, 0);
    });

    test('statusProvider 抛异常时也不调用 runner', () async {
      final env = _ReaderEnv();
      final throwingReader = HerdrHyperlinkHelperReader(
        runner: env.runner,
        statusProvider: () => throw StateError('no status'),
        cacheProvider: () => env.cache,
        enabled: () => true,
      );
      final r = await throwingReader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r, isNull);
      expect(env.runner.calls, 0);
    });

    test('每轮 poll 传入尚未就绪的 status（默认 HerdrStatus()）多次时，'
        'runner 一次也不会被调用（与 caret 一样保持 0 次；ensureStatus 的重试'
        '属于 reader 的职责之外）', () async {
      final env = _ReaderEnv();
      env.status = const HerdrStatus(); // serverProtocol 默认值（视为未就绪）
      // 模拟多次轮询触发 read，SSH 调用（runner）次数依然为 0。
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(env.runner.calls, 0);
    });

    test('已有缓存（TTL 内）但中途关闭设置时返回 null（'
        '不调用 runner）', () async {
      final env = _ReaderEnv();
      final r1 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r1, isNotNull);
      expect(env.runner.calls, 1);

      env.enabled = false;
      env.now = env.now.add(const Duration(milliseconds: 100)); // TTL 内
      final r2 = await env.reader.read(paneId: 'w1:p1', cols: 80, rows: 24);
      expect(r2, isNull); // 关闭开关后连 TTL 内的缓存也不返回
      expect(env.runner.calls, 1); // 没有额外调用 runner
    });
  });
}
