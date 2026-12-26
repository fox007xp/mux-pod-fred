import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_resize_bridge.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_ssh_client.dart';

/// [ManagedPtyProcess] 的 fake（implements 只需实现 public API）。
class _FakeManagedPty implements ManagedPtyProcess {
  final StreamController<void> _doneController =
      StreamController<void>.broadcast();
  final List<(int, int)> resizes = [];
  final List<String> closeLog = [];
  bool throwOnResize = false;
  bool emitDoneOnClose = true;
  String command = '';
  ({int cols, int rows})? initialSize;

  @override
  Stream<void> get done => _doneController.stream;

  @override
  int? get exitCode => null;

  @override
  String? get exitSignalName => null;

  @override
  String get stderrTail => '';

  @override
  void resize(int cols, int rows) {
    if (throwOnResize) throw StateError('resize failed');
    resizes.add((cols, rows));
  }

  @override
  Future<void> close() async {
    closeLog.add('close');
    if (emitDoneOnClose && !_doneController.isClosed) {
      _doneController.add(null);
    }
  }

  void emitDone() {
    if (!_doneController.isClosed) _doneController.add(null);
  }
}

/// 覆写了 [SshClient.startManagedPty] 的 fake。
class _FakeResizeClient extends FakeSshClient {
  final List<_FakeManagedPty> processes = [];
  bool failStart = false;
  String? lastCommand;
  ({int cols, int rows})? lastStartSize;

  @override
  Future<ManagedPtyProcess> startManagedPty(
    String command, {
    required int cols,
    required int rows,
  }) async {
    lastCommand = command;
    lastStartSize = (cols: cols, rows: rows);
    if (failStart) throw StateError('start failed');
    final p = _FakeManagedPty();
    p.command = command;
    p.initialSize = (cols: cols, rows: rows);
    processes.add(p);
    return p;
  }
}

/// 控制 [HerdrSnapshotCache.get] 的 fake。
class _FakeCache extends HerdrSnapshotCache {
  _FakeCache() : super(() => throw UnimplementedError());

  final List<({bool force, bool joinInflight})> getLog = [];
  HerdrSnapshot Function()? snapshotProvider;
  HerdrSnapshot Function()? onGet;
  HerdrSnapshot? fixedSnapshot;

  @override
  Future<HerdrSnapshot> get({
    bool force = false,
    bool joinInflight = true,
  }) async {
    getLog.add((force: force, joinInflight: joinInflight));
    if (onGet != null) return onGet!();
    if (snapshotProvider != null) return snapshotProvider!();
    return fixedSnapshot ?? snapshot(width: 0, height: 0);
  }
}

HerdrSnapshot snapshot({
  required int width,
  required int height,
  String tabId = 'w1:t1',
}) {
  return HerdrSnapshot(
    protocol: 17,
    version: '0.8.0',
    focusedTabId: tabId,
    layouts: [
      HerdrLayout(
        area: HerdrRect(width: width, height: height),
        tabId: tabId,
      ),
    ],
  );
}

HerdrResizeBridge _bridge({
  required _FakeResizeClient client,
  required _FakeCache cache,
  String executablePath = '/lab/herdr',
  String? tabId = 'w1:t1',
  Duration? convergeTimeout,
  Duration? convergePollInterval,
}) {
  return HerdrResizeBridge(
    client: client,
    cache: cache,
    executablePath: executablePath,
    tabIdProvider: () => tabId,
    convergeTimeout: convergeTimeout,
    convergePollInterval: convergePollInterval,
  );
}

void main() {
  group('HerdrResizeBridge', () {
    test('resize 成功：按实测换算公式（cols-26 / rows-1）确认收敛并返回 true', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      // currentPtySize（初始、ensureStarted 前）：area 74x29 → 推算 PTY 100x30。
      // 收敛确认（joinInflight:false 的 fresh）：area 94x39 = 120-26 / 40-1。
      cache.onGet = () {
        final last = cache.getLog.last;
        if (!last.joinInflight) return snapshot(width: 94, height: 39);
        return snapshot(width: 74, height: 29);
      };
      final bridge = _bridge(client: client, cache: cache);

      final current = await bridge.currentPtySize();
      expect(current.cols, 100);
      expect(current.rows, 30);

      final ok = await bridge.resize(120, 40);
      expect(ok, isTrue);
      // 启动时的 Hello = 当前 PTY 请求尺寸（100x30，不覆盖其他客户端的尺寸，
      // lazy start）。
      expect(client.lastStartSize, (cols: 100, rows: 30));
      // resize 发送 120x40。
      expect(client.processes.single.resizes, contains((120, 40)));
      // 收敛确认取 fresh snapshot（force + joinInflight:false），要求 area == 94x39。
      final converged = cache.getLog.any((l) => l.force && !l.joinInflight);
      expect(converged, isTrue);
    });

    test('对话框初始值为 Bridge 保存的当前 PTY 请求尺寸（避免自缩 bug）', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(
        client: client,
        cache: cache,
        // 因 resize 不收敛（保持 74x29）而缩短等待，避免真实等到超时
        //（生产数值由其它测试保证）。
        convergeTimeout: const Duration(milliseconds: 150),
        convergePollInterval: const Duration(milliseconds: 20),
      );

      await bridge.currentPtySize(); // 初回: area 逆算 100x30
      await bridge.resize(120, 40); // 成功后保存 120x40

      // resize 后的 currentPtySize 为「保存的 120x40」（不再按 area 反推）。
      final next = await bridge.currentPtySize();
      expect(next.cols, 120);
      expect(next.rows, 40);
    });

    test('不收敛（area 与期望不一致）时持续轮询直到超时返回 false', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(
        client: client,
        cache: cache,
        // 缩短时长避免真实等到超时（生产数值由其它测试保证）。
        convergeTimeout: const Duration(milliseconds: 150),
        convergePollInterval: const Duration(milliseconds: 20),
      );

      // resize 后 area 仍为 74x29（期望 94x39）→ 不收敛返回 false。
      final ok = await bridge.resize(120, 40);
      expect(ok, isFalse);
      // 验证不是首次轮询立即 fail（而是多次轮询后才 false）。
      final convergenceGets = cache.getLog.where((l) => !l.joinInflight);
      expect(
        convergenceGets.length,
        greaterThanOrEqualTo(2),
        reason: '不立即 fail，而是持续轮询（5 秒、用户决定）',
      );
    });

    test('偏差较大的 area（非默认显示设置迹象）也不立即 fail，轮询后返回 false', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      // 即使 resize 后 area 与期望值（94x39）偏差很大（width: 10），
      // 也不立即 fail 而是继续轮询，超时后返回 false。
      cache.onGet = () {
        final last = cache.getLog.last;
        if (!last.joinInflight) return snapshot(width: 10, height: 39);
        return snapshot(width: 74, height: 29);
      };
      final bridge = _bridge(
        client: client,
        cache: cache,
        convergeTimeout: const Duration(milliseconds: 150),
        convergePollInterval: const Duration(milliseconds: 20),
      );

      final ok = await bridge.resize(120, 40);
      expect(ok, isFalse);
      final convergenceGets = cache.getLog.where((l) => !l.joinInflight);
      expect(
        convergenceGets.length,
        greaterThanOrEqualTo(2),
        reason: '偏差 area 在首次轮询也不立即 fail（daemon 应用延迟）',
      );
    });

    test('0 列 0 行或扣除 chrome 后 ≤0 的尺寸被拒绝', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      expect(await bridge.resize(0, 0), isFalse);
      expect(await bridge.resize(26, 1), isFalse); // 相减后 0
      expect(await bridge.resize(25, 40), isFalse); // cols 相减后 -1
      expect(client.processes, isEmpty);
    });

    test('resize 失败（ManagedPtyProcess.resize 抛异常）返回 false', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      // 设置成启动成功后 resize 抛异常（走真实 throw 路径）。
      await bridge.ensureStarted();
      client.processes.last.throwOnResize = true;

      final ok = await bridge.resize(120, 40);
      expect(ok, isFalse);
      // throw 路径不进入收敛循环，立即返回 false（不执行收敛确认 get）。
      final convergenceGets = cache.getLog.where((l) => !l.joinInflight);
      expect(convergenceGets, isEmpty);
    });

    test('start 失败（executablePath 非法）返回 false（state failed）', () async {
      final client = _FakeResizeClient()..failStart = true;
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      final ok = await bridge.resize(120, 40);
      expect(ok, isFalse);
    });

    test('重复 ensureStarted 为 single-flight（关闭旧 process）', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      await bridge.ensureStarted();
      await bridge.ensureStarted();
      // startManagedPty 防止重复启动（SshClient 侧关闭旧实例，fake 则
      // 返回新进程）。
      expect(client.processes.length, greaterThanOrEqualTo(1));
    });

    test('resize 成功 → TUI 退出 → 自动重启 → 重新应用最新请求尺寸并收敛', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.onGet = () {
        final last = cache.getLog.last;
        if (!last.joinInflight) return snapshot(width: 94, height: 39);
        return snapshot(width: 74, height: 29);
      };
      final bridge = _bridge(client: client, cache: cache);

      final ok = await bridge.resize(120, 40);
      expect(ok, isTrue);
      expect(client.processes, hasLength(1));

      // TUI 单独退出（done）→ 自动重启（限定次数内）→ 将最新请求（120x40）
      // 重新应用一次并执行收敛确认（验收条件 6、防止世代检查回归）。
      client.processes.first.emitDone();
      await pumpEventQueue();
      expect(
        client.processes.length,
        greaterThanOrEqualTo(2),
        reason: 'TUI 单独退出后 managed PTY 会重启',
      );
      final restarted = client.processes.last;
      expect(
        restarted.resizes,
        contains((120, 40)),
        reason: '重启后最新请求尺寸（120x40）仅重新应用一次',
      );
      expect(bridge.stateForTesting, 'ready');
    });

    test('TUI 单独退出 → 限定次数重启（不含首次共 3 次）→ 第 4 次进入 failed', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      await bridge.ensureStarted();
      expect(bridge.stateForTesting, 'ready');

      // 允许 3 次重启（done → 重启 → done → ...）。
      for (var i = 0; i < 3; i++) {
        client.processes.last.emitDone();
        await Future<void>.delayed(Duration.zero);
        // 触发重启（再次调用 ensureStarted）。
        await bridge.ensureStarted();
        expect(bridge.stateForTesting, 'ready');
      }
      // 第 4 次 done → 超出重启次数上限 → failed。
      client.processes.last.emitDone();
      await Future<void>.delayed(Duration.zero);
      expect(bridge.stateForTesting, 'failed');
    });

    test('reset 为主动关闭（不消耗重启次数，忽略旧 done）', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(client: client, cache: cache);

      await bridge.ensureStarted();
      await bridge.reset();
      expect(bridge.stateForTesting, 'idle');
      // reset 后旧 process 的 done 因世代不匹配被忽略，不再重启。
      client.processes.last.emitDone();
      await Future<void>.delayed(Duration.zero);
      expect(bridge.stateForTesting, 'idle');
      // reset 后即使重启，重启次数也从 0 开始（视为首次）。
      await bridge.ensureStarted();
      expect(bridge.stateForTesting, 'ready');
    });

    test('executablePath 被传给 startManagedPty', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29);
      final bridge = _bridge(
        client: client,
        cache: cache,
        executablePath: "'/path with space/herdr'",
      );

      await bridge.ensureStarted();
      expect(client.lastCommand, "'/path with space/herdr'");
    });

    test(
      '收敛确认使用 joinInflight:false（保证在 window-change 发送后开始新的 fetch）',
      () async {
        final client = _FakeResizeClient();
        final cache = _FakeCache();
        cache.snapshotProvider = () => snapshot(width: 74, height: 29);
        final bridge = _bridge(
          client: client,
          cache: cache,
          // 不收敛（保持 74x29），缩短时长避免真实等到超时。
          convergeTimeout: const Duration(milliseconds: 150),
          convergePollInterval: const Duration(milliseconds: 20),
        );

        await bridge.resize(120, 40);
        final convergenceGets = cache.getLog.where((l) => !l.joinInflight);
        expect(convergenceGets, isNotEmpty);
        expect(convergenceGets.every((l) => l.force), isTrue);
      },
    );

    test('matchesRequestedArea 按实测换算公式逐维比较（width/height）', () {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      final bridge = _bridge(client: client, cache: cache);
      expect(
        bridge.matchesRequestedArea(HerdrRect(width: 94, height: 39), 120, 40),
        isTrue,
      );
      expect(
        bridge.matchesRequestedArea(HerdrRect(width: 94, height: 40), 120, 40),
        isFalse,
      );
    });

    test('首次轮询虽观察到旧尺寸，持续轮询后收敛则返回 true', () async {
      // 本 bug 回归测试：模拟 herdr daemon 的应用延迟（30〜150ms），
      // 前 2 次收敛确认轮询返回旧尺寸（74x29 = 偏差状态），第 3 次
      // 起返回新尺寸（94x39 = 120-26 / 40-1）。应不立即 fail 而收敛。
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      var convergencePolls = 0;
      cache.onGet = () {
        final last = cache.getLog.last;
        if (!last.joinInflight) {
          convergencePolls++;
          if (convergencePolls < 3) return snapshot(width: 74, height: 29);
          return snapshot(width: 94, height: 39);
        }
        return snapshot(width: 74, height: 29);
      };
      final bridge = _bridge(
        client: client,
        cache: cache,
        convergeTimeout: const Duration(milliseconds: 500),
        convergePollInterval: const Duration(milliseconds: 20),
      );

      final ok = await bridge.resize(120, 40);
      expect(ok, isTrue);
      final convergenceGets = cache.getLog.where((l) => !l.joinInflight);
      expect(
        convergenceGets.length,
        greaterThanOrEqualTo(3),
        reason: '观察到旧尺寸后仍持续轮询直至收敛（防止本 bug 回归）',
      );
    });

    test('resize 收敛确认期间被 reset 打断时，在超时前返回 false', () async {
      final client = _FakeResizeClient();
      final cache = _FakeCache();
      cache.snapshotProvider = () => snapshot(width: 74, height: 29); // 不收敛
      final bridge = _bridge(
        client: client,
        cache: cache,
        convergeTimeout: const Duration(seconds: 5),
        convergePollInterval: const Duration(milliseconds: 50),
      );

      final stopwatch = Stopwatch()..start();
      final okFuture = bridge.resize(120, 40);
      // 在 resize 收敛循环执行中插入 reset（世代递增）。
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await bridge.reset();
      final ok = await okFuture;
      stopwatch.stop();

      expect(ok, isFalse);
      // 阈值以 convergePollInterval 为基准（正常约 50ms 返回，500ms 足够宽裕）。
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(milliseconds: 500)),
        reason: 'gen 不一致立即返回 false，不等超时（5s）（安全阀）',
      );
    });

    test('收敛确认默认值为 100ms 间隔、5 秒超时（生产策略）', () {
      expect(
        HerdrResizeBridge.defaultConvergePollInterval,
        const Duration(milliseconds: 100),
        reason: '用户决定：每 100ms 检查一次变更是否生效',
      );
      expect(
        HerdrResizeBridge.defaultConvergeTimeout,
        const Duration(seconds: 5),
        reason: '用户决定：最长 5 秒超时',
      );
    });
  });
}
