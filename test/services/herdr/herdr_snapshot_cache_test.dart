import 'dart:async';

import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_ssh_client.dart';

HerdrSnapshot _snap(String tag) => HerdrSnapshot(
  protocol: 17,
  version: tag,
  focusedPaneId: 'w1:p1',
  workspaces: const [HerdrWorkspace(id: 'w1', label: 'ws', number: 1)],
  tabs: const [HerdrTab(id: 'w1:t1', workspaceId: 'w1', label: '1', number: 1)],
  panes: const [HerdrPane(id: 'w1:p1', workspaceId: 'w1', tabId: 'w1:t1')],
);

/// 支持替换 snapshot 返回值的 [HerdrAdapter] fake 实现。
///
/// 每个实例的 identity 都不同，因此可通过 `identical` 检测 adapter 被替换
/// （模拟断线重连场景）并编写测试。
class _FakeSnapshotAdapter extends HerdrAdapter {
  _FakeSnapshotAdapter(this._responses, {this.gate}) : super(FakeSshClient());

  final List<HerdrSnapshot> _responses;
  final Completer<void>? gate;
  int snapshotCalls = 0;

  @override
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async {
    snapshotCalls++;
    if (gate != null) await gate!.future;
    final index = snapshotCalls - 1;
    return _responses[index >= _responses.length
        ? _responses.length - 1
        : index];
  }
}

/// 仅第一次 snapshot 请求失败的 fake（用于验证 joinInflight:false 的失败重试）。
class _FailingOnceAdapter extends _FakeSnapshotAdapter {
  _FailingOnceAdapter(super.responses);

  bool _failed = false;

  @override
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async {
    snapshotCalls++;
    if (!_failed) {
      _failed = true;
      throw StateError('fetch failed');
    }
    final index = snapshotCalls - 1;
    return _responses[index >= _responses.length
        ? _responses.length - 1
        : index];
  }
}

void main() {
  group('HerdrSnapshotCache TTL', () {
    test('TTL 有效期内直接返回缓存，不调用 adapter.snapshot', () async {
      final adapter = _FakeSnapshotAdapter([_snap('a')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
      );

      final first = await cache.get();
      expect(first.version, 'a');
      expect(adapter.snapshotCalls, 1);
      expect(cache.epoch, 0); // 首次获取不计入世代递增（只有 force 或替换 adapter 才递增）

      final second = await cache.get();
      expect(identical(first, second), isTrue);
      expect(adapter.snapshotCalls, 1);
      expect(cache.epoch, 0); // 返回缓存时世代号不变
    });

    test('TTL 过期后重新拉取（世代号不增加）', () async {
      var now = DateTime(2026, 1, 1, 0, 0, 0);
      final adapter = _FakeSnapshotAdapter([_snap('a'), _snap('b')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
        clock: () => now,
      );

      final first = await cache.get();
      expect(first.version, 'a');
      expect(adapter.snapshotCalls, 1);

      now = now.add(const Duration(seconds: 6)); // TTL 超過
      final second = await cache.get();
      expect(second.version, 'b');
      expect(adapter.snapshotCalls, 2);
      // TTL 过期的普通重新拉取不改变目标对象，因此世代号保持不变
      expect(cache.epoch, 0);
    });

    test('自定义 TTL 生效（短 TTL 下立即重新拉取）', () async {
      final adapter = _FakeSnapshotAdapter([_snap('a'), _snap('b')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(milliseconds: 1),
      );
      await cache.get();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final second = await cache.get();
      expect(second.version, 'b');
      expect(adapter.snapshotCalls, 2);
    });
  });

  group('HerdrSnapshotCache forceFresh', () {
    test('force: true 时即使在 TTL 内也重新拉取并将世代号加一', () async {
      var now = DateTime(2026, 1, 1, 0, 0, 0);
      final adapter = _FakeSnapshotAdapter([_snap('a'), _snap('b')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
        clock: () => now,
      );

      await cache.get();
      expect(cache.epoch, 0);

      final forced = await cache.get(force: true);
      expect(forced.version, 'b');
      expect(adapter.snapshotCalls, 2);
      expect(cache.epoch, 1); // force 会使世代号加一
    });
  });

  group('HerdrSnapshotCache single-flight', () {
    test('并发调用合并为一次 snapshot 执行', () async {
      final gate = Completer<void>();
      final adapter = _FakeSnapshotAdapter([_snap('a')], gate: gate);
      final cache = HerdrSnapshotCache(() => adapter);

      final f1 = cache.get();
      final f2 = cache.get();
      final f3 = cache.get();

      gate.complete();
      final results = await Future.wait([f1, f2, f3]);

      expect(adapter.snapshotCalls, 1);
      expect(results.every((r) => r.version == 'a'), isTrue);
    });
  });

  group('HerdrSnapshotCache adapter swap (identical 検出)', () {
    test('替换 adapter 后自动重新拉取并使世代号加一', () async {
      var now = DateTime(2026, 1, 1, 0, 0, 0);
      final adapterA = _FakeSnapshotAdapter([_snap('a')]);
      final adapterB = _FakeSnapshotAdapter([_snap('b')]);
      var current = adapterA;
      final cache = HerdrSnapshotCache(
        () => current,
        ttl: const Duration(seconds: 5),
        clock: () => now,
      );

      final first = await cache.get();
      expect(first.version, 'a');
      expect(adapterA.snapshotCalls, 1);
      expect(cache.epoch, 0);

      // 模拟重连场景：adapter 实例被替换为新对象
      current = adapterB;
      final second = await cache.get();
      expect(second.version, 'b');
      expect(adapterB.snapshotCalls, 1);
      expect(adapterA.snapshotCalls, 1); // 旧的 adapter A 不再被调用
      expect(cache.epoch, 1); // 检测到实例替换使世代号加一
    });

    test('未替换实例时返回缓存且世代号不变', () async {
      var now = DateTime(2026, 1, 1, 0, 0, 0);
      final adapter = _FakeSnapshotAdapter([_snap('a')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
        clock: () => now,
      );

      await cache.get();
      expect(cache.epoch, 0);

      final again = await cache.get();
      expect(again.version, 'a');
      expect(adapter.snapshotCalls, 1);
      expect(cache.epoch, 0); // 无替换且处于 TTL 内 → 世代号不变
    });
  });

  group('HerdrSnapshotCache invalidate', () {
    test('调用 invalidate 后下一次 get 会重新拉取', () async {
      final adapter = _FakeSnapshotAdapter([_snap('a'), _snap('b')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
      );

      await cache.get();
      expect(cache.hasSnapshot, isTrue);
      expect(adapter.snapshotCalls, 1);

      cache.invalidate(); // 模拟服务端宕机后的缓存失效
      expect(cache.hasSnapshot, isFalse);

      final again = await cache.get();
      expect(again.version, 'b');
      expect(adapter.snapshotCalls, 2);
      // 缓存失效本身不代表显示目标切换，所以世代号不变
      expect(cache.epoch, 0);
    });
  });

  group('HerdrSnapshotCache joinInflight', () {
    test('joinInflight:false 会等待正在进行的请求完成后再发起新请求', () async {
      final gate = Completer<void>();
      final adapter = _FakeSnapshotAdapter([
        _snap('a'),
        _snap('b'),
      ], gate: gate);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
      );

      // 启动第一次拉取（当前被 gate 阻塞）。
      final firstFuture = cache.get();
      await Future<void>.delayed(Duration.zero);
      expect(adapter.snapshotCalls, 1);

      // joinInflight:false：不合并进进行中的拉取，而是在其完成后必定发起新拉取。
      final secondFuture = cache.get(force: true, joinInflight: false);
      await Future<void>.delayed(Duration.zero);
      // 在 gate 未完成前第二次拉取不会启动（处于等待状态）。
      expect(adapter.snapshotCalls, 1);

      gate.complete();
      final first = await firstFuture;
      expect(first.version, 'a');
      final second = await secondFuture;
      expect(second.version, 'b');
      expect(adapter.snapshotCalls, 2);
    });

    test('上一次拉取失败时忽略该失败并发起新拉取（joinInflight:false）', () async {
      final adapter = _FailingOnceAdapter([_snap('a')]);
      final cache = HerdrSnapshotCache(
        () => adapter,
        ttl: const Duration(seconds: 5),
      );

      // 第一次拉取失败（异常向外抛出）。
      await expectLater(
        cache.get(force: true, joinInflight: false),
        throwsA(isA<StateError>()),
      );

      // 第二次拉取忽略前一次进行中的失败记录，重新请求并成功。
      final result = await cache.get(force: true, joinInflight: false);
      expect(result.version, 'a');
      expect(adapter.snapshotCalls, 2);
    });
  });
}
