/// HerdrCaretComposer 的链接类方法（普通超链接与滚动
/// 模式链接的准备、当前 pane 的解析、viewport 确定的保持）的测试。
///
/// 用手写 fake（[FakeHerdrCaretHost]）实现 `HerdrCaretHost`。fake 与
/// 辅助函数放在 `helpers/herdr_caret_composer_fakes.dart`。
library;

import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/herdr/herdr_caret.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show
        HerdrScrollbackLinkHelperRunner,
        ScrollbackLinkRestore,
        ScrollbackLinksResult,
        ScrollbackLinkWindow;
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_ssh_client.dart';

import '../helpers/herdr_caret_composer_fakes.dart';

void main() {
  group('HerdrCaretComposer.setupHyperlinkProduction', () {
    testWidgets('设置 OFF 时不构建 hyperlinkReader', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: false,
          ),
        ),
      );
      final composer = HerdrCaretComposer(host);

      await composer.setupHyperlinkProduction(ssh);

      expect(host.hyperlinkReader, isNull);
      expect(host.setFrameReaderCalls, 0);
    });

    testWidgets('没有 snapshotCache 时不做任何事', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: true,
          ),
        ),
      );
      final composer = HerdrCaretComposer(host);

      await composer.setupHyperlinkProduction(ssh);

      expect(host.hyperlinkReader, isNull);
      expect(host.setFrameReaderCalls, 0);
    });
  });

  group('HerdrCaretComposer.resolveInjectedScrollbackLinkRunner / '
      'setupScrollbackLinkReader', () {
    testWidgets('设置 OFF 时即使有注入 runner 也返回 null', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: false,
          ),
        ),
      );
      host.injectedScrollbackLinkHelperRunnerValue =
          _FakeScrollbackLinkRunner();
      final composer = HerdrCaretComposer(host);

      expect(composer.resolveInjectedScrollbackLinkRunner(), isNull);
    });

    testWidgets('设置 ON 且有注入时返回它（不调用生产 SSH）', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: true,
          ),
        ),
      );
      final runner = _FakeScrollbackLinkRunner();
      host.injectedScrollbackLinkHelperRunnerValue = runner;
      final composer = HerdrCaretComposer(host);

      expect(composer.resolveInjectedScrollbackLinkRunner(), same(runner));
    });

    testWidgets('setupScrollbackLinkReader 在设置 OFF 时不做任何事', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: false,
          ),
        ),
      );
      host.scrollbackLinkCache = ScrollbackLinkCache();
      final composer = HerdrCaretComposer(host);

      await composer.setupScrollbackLinkReader(ssh);

      expect(host.scrollbackLinkReader, isNull);
    });

    testWidgets('setupScrollbackLinkReader 在没有 scrollbackLinkCache 时不做任何事', (
      tester,
    ) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: true,
          ),
        ),
      );
      final composer = HerdrCaretComposer(host);

      await composer.setupScrollbackLinkReader(ssh);

      expect(host.scrollbackLinkReader, isNull);
    });

    testWidgets('setupScrollbackLinkReader 在已有注入 runner 时不做任何事（提前 return）', (
      tester,
    ) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(
          tester,
          ssh,
          settings: const AppSettings(
            keepScreenOn: false,
            experimentalHerdrHyperlinksEnabled: true,
          ),
        ),
      );
      host.scrollbackLinkCache = ScrollbackLinkCache();
      host.injectedScrollbackLinkHelperRunnerValue =
          _FakeScrollbackLinkRunner();
      final composer = HerdrCaretComposer(host);

      await composer.setupScrollbackLinkReader(ssh);

      expect(host.scrollbackLinkReader, isNull);
    });
  });

  group('HerdrCaretComposer.currentScrollbackLinkPane', () {
    testWidgets('rect 的 width 与 height 都为 0 时返回 null'
        '（v0.7.5 中 client 从未 attach 期间 rect/area 为'
        '0x0）', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.currentPaneIdValue = 'w1:p1';
      host.snapshotCacheValue = await _cacheWithPaneRect(
        paneId: 'w1:p1',
        rect: const HerdrRect(width: 0, height: 0),
      );
      final composer = HerdrCaretComposer(host);

      expect(composer.currentScrollbackLinkPane(), isNull);
    });

    testWidgets('rect 不为 0x0 时返回 paneId、cols、rows（回归确认）', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.currentPaneIdValue = 'w1:p1';
      host.snapshotCacheValue = await _cacheWithPaneRect(
        paneId: 'w1:p1',
        rect: const HerdrRect(width: 120, height: 40),
      );
      final composer = HerdrCaretComposer(host);

      final pane = composer.currentScrollbackLinkPane();
      expect(pane?.paneId, 'w1:p1');
      expect(pane?.cols, 120);
      expect(pane?.rows, 40);
    });

    testWidgets('viewportRows 由 snapshot.paneFor(paneId)?.viewportRows 传入', (
      tester,
    ) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.currentPaneIdValue = 'w1:p1';
      host.snapshotCacheValue = await _cacheWithPaneRect(
        paneId: 'w1:p1',
        rect: const HerdrRect(width: 120, height: 40),
        viewportRows: 23,
      );
      final composer = HerdrCaretComposer(host);

      expect(composer.currentScrollbackLinkPane()?.viewportRows, 23);
    });

    testWidgets('flat panes[] 中没有 paneId 时 viewportRows 为 null'
        '（snapshot.paneFor 返回 null 的路径）', (tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.currentPaneIdValue = 'w1:p1';
      host.snapshotCacheValue = await _cacheWithPaneRect(
        paneId: 'w1:p1',
        rect: const HerdrRect(width: 120, height: 40),
        includeFlatPane: false,
      );
      final composer = HerdrCaretComposer(host);

      expect(composer.currentScrollbackLinkPane()?.viewportRows, isNull);
    });
  });

  group('HerdrCaretComposer.notifyViewportSettled / '
      'onScrollbackLinkReaderAssigned', () {
    // 生产环境的 setupScrollbackLinkReader 经由 HerdrCaretHelperManifest.load()
    // （经 rootBundle 读取资源），但在该集成测试环境中
    // 无法到达（同 terminal_screen_herdr_caret_test.dart 中
    // “caret 与 hyperlinks 都 ON 时 status 获取也合并为 1 次”测试内的
    // 注释相同的限制）。因此 reader 赋值不经过 setupScrollbackLinkReader，
    // 而是用直接调用 buildScrollbackLinkReader 来模拟，
    // 并直接调用 onScrollbackLinkReaderAssigned（生产环境中由
    // setupScrollbackLinkReader 的成功路径、HerdrLinkComposer.setupScrollbackLinkReader 调用），
    // 验证“赋值前到达的 settle 在赋值后只重发 1 次”
    // 这一核心部分。
    const identity = (identity: 'id-1', generation: 1);
    const lineCount = 2;
    const range = (top: 0, bottom: 1);

    Future<FakeHerdrCaretHost> buildReadyHost(WidgetTester tester) async {
      final ssh = FakeSshClient();
      final host = FakeHerdrCaretHost(ref: await pumpRefFor(tester, ssh));
      host.scrollbackLinkCache = ScrollbackLinkCache();
      host.currentPaneIdValue = 'w1:p1';
      host.bodyLinesForValue = const ['line0', 'line1'];
      host.currentSnapshotIdentityValue = identity;
      host.snapshotCacheValue = await _cacheWithPaneRect(
        paneId: 'w1:p1',
        rect: const HerdrRect(width: 120, height: 40),
      );
      return host;
    }

    testWidgets('reader 未赋值期间到达的 settle，在赋值后只重发 1 次', (tester) async {
      final host = await buildReadyHost(tester);
      final composer = HerdrCaretComposer(host);
      final runner = _WorkingScrollbackLinkRunner();

      // reader 未赋值（相当于 setupScrollbackLinkReader 的 manifest 读取
      // await 进行中）时 settle 到达。
      composer.notifyViewportSettled(identity, lineCount, range);
      expect(host.scrollbackLinkReader, isNull, reason: '未赋值期间不应转发');

      // reader 赋值完成（生产环境: setupScrollbackLinkReader 的
      // 成功路径）。
      host.scrollbackLinkReader = composer.buildScrollbackLinkReader(runner);
      composer.onScrollbackLinkReaderAssigned();

      // 经过 400ms 停止等待后只往返 1 次。
      await tester.pump(const Duration(milliseconds: 500));
      expect(runner.calls, 1, reason: '赋值前到达的 settle 在赋值后只重发 1 次');
    });

    testWidgets('对照: 不调用 onScrollbackLinkReaderAssigned 时，赋值后也不应发生往返'
        '（确认 reader 未赋值期间 settle 被丢弃）', (tester) async {
      final host = await buildReadyHost(tester);
      final composer = HerdrCaretComposer(host);
      final runner = _WorkingScrollbackLinkRunner();

      composer.notifyViewportSettled(identity, lineCount, range);
      host.scrollbackLinkReader = composer.buildScrollbackLinkReader(runner);
      // 不调用 onScrollbackLinkReaderAssigned。

      await tester.pump(const Duration(milliseconds: 500));
      expect(runner.calls, 0, reason: '不调用重发时不应发生往返（对照）');
    });

    testWidgets('已退出 select 模式时不再重发', (tester) async {
      final host = await buildReadyHost(tester);
      host.isSelectModeActiveValue = false;
      final composer = HerdrCaretComposer(host);
      final runner = _WorkingScrollbackLinkRunner();

      composer.notifyViewportSettled(identity, lineCount, range);
      host.scrollbackLinkReader = composer.buildScrollbackLinkReader(runner);
      composer.onScrollbackLinkReaderAssigned();

      await tester.pump(const Duration(milliseconds: 500));
      expect(runner.calls, 0, reason: '已退出 select 模式时不应重发');
    });
  });

  group('HerdrCaretComposer 准备期间快照被替换的情况', () {
    const settings = AppSettings(
      keepScreenOn: false,
      experimentalHerdrHyperlinksEnabled: true,
    );

    // setup 系读取 snapshotCache 的顺序是: 第 1 次为开始时获取、
    // 第 2 次为 manifest 读取后的确认、第 3 次为 installer 获取后的确认。
    Future<FakeHerdrCaretHost> pumpHost(
      WidgetTester tester,
      FakeSshClient ssh, {
      int? swapOnRead,
    }) async {
      final host = FakeHerdrCaretHost(
        ref: await pumpRefFor(tester, ssh, settings: settings),
      );
      host.snapshotCacheValue = HerdrSnapshotCache(() => HerdrAdapter(ssh));
      host.frameAdapterValue = HerdrAdapter(ssh);
      host.scrollbackLinkCache = ScrollbackLinkCache();
      if (swapOnRead != null) {
        host.swapSnapshotCacheTo = HerdrSnapshotCache(() => HerdrAdapter(ssh));
        host.swapSnapshotCacheOnRead = swapOnRead;
      }
      return host;
    }

    testWidgets('setupHyperlinkProduction 在 manifest 读取期间被替换时'
        ' 不注册 hyperlinkReader', (tester) async {
      final ssh = FakeSshClient();

      final control = await pumpHost(tester, ssh);
      await tester.runAsync(
        () => HerdrCaretComposer(control).setupHyperlinkProduction(ssh),
      );
      expect(control.hyperlinkReader, isNotNull, reason: '未被替换时应注册');
      expect(control.setFrameReaderCalls, 1);

      final host = await pumpHost(tester, ssh, swapOnRead: 2);
      await tester.runAsync(
        () => HerdrCaretComposer(host).setupHyperlinkProduction(ssh),
      );
      expect(host.hyperlinkReader, isNull);
      expect(host.setFrameReaderCalls, 0);
    });

    testWidgets('setupHyperlinkProduction 在等待 installer 获取期间被替换时'
        ' 不注册 hyperlinkReader', (tester) async {
      final ssh = FakeSshClient();

      final host = await pumpHost(tester, ssh, swapOnRead: 3);
      await tester.runAsync(
        () => HerdrCaretComposer(host).setupHyperlinkProduction(ssh),
      );
      expect(host.hyperlinkReader, isNull);
      expect(host.setFrameReaderCalls, 0);
    });

    testWidgets('setupScrollbackLinkReader 在 manifest 读取期间或 installer 获取的'
        '等待期间任一时刻被替换，都不注册 reader', (tester) async {
      final ssh = FakeSshClient();

      final control = await pumpHost(tester, ssh);
      await tester.runAsync(
        () => HerdrCaretComposer(control).setupScrollbackLinkReader(ssh),
      );
      expect(control.scrollbackLinkReader, isNotNull, reason: '未被替换时应注册');

      for (final swapOnRead in [2, 3]) {
        final host = await pumpHost(tester, ssh, swapOnRead: swapOnRead);
        await tester.runAsync(
          () => HerdrCaretComposer(host).setupScrollbackLinkReader(ssh),
        );
        expect(
          host.scrollbackLinkReader,
          isNull,
          reason: '第 $swapOnRead 次读取时被替换的情况',
        );
      }
    });
  });
}

/// 把 [paneId] 上带固定 [rect] 的单 layout snapshot 投入 [HerdrSnapshotCache]
/// 并返回（用于 [HerdrCaretComposer.currentScrollbackLinkPane]
/// 测试。不经 `HerdrCaretHelperManifest.load()` 的验证方针与
/// 现有 [testManifest] 相同）。
Future<HerdrSnapshotCache> _cacheWithPaneRect({
  required String paneId,
  required HerdrRect rect,
  // 为了能测试 snapshot.paneFor(paneId) -> viewportRows 的接线，
  // 另外准备 flat 的 panes[]（HerdrPane）。
  // 保持 null 时 `HerdrPane.viewportRows` 为未设置（null）。
  int? viewportRows,
  // 是否在 flat panes[] 中包含该 paneId（不包含时
  // `snapshot.paneFor(paneId)` 为 null，viewportRows 也为 null，
  // 用于确认该行为的测试开关）。
  bool includeFlatPane = true,
}) async {
  final adapter = _FakeSnapshotAdapter()
    ..snapshotValue = HerdrSnapshot(
      panes: includeFlatPane
          ? [
              HerdrPane(
                id: paneId,
                workspaceId: 'w1',
                tabId: 'w1:t1',
                viewportRows: viewportRows,
              ),
            ]
          : const [],
      layouts: [
        HerdrLayout(
          panes: [HerdrLayoutPane(paneId: paneId, rect: rect)],
        ),
      ],
    );
  final cache = HerdrSnapshotCache(() => adapter);
  await cache.get();
  return cache;
}

/// 用固定值替换 [HerdrAdapter.snapshot] 的 fake（currentScrollbackLinkPane 测试用）。
class _FakeSnapshotAdapter extends HerdrAdapter {
  _FakeSnapshotAdapter() : super(FakeSshClient());

  HerdrSnapshot snapshotValue = const HerdrSnapshot();

  @override
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async => snapshotValue;
}

/// 实际会成功的 scrollback-links runner fake（notifyViewportSettled / onScrollbackLinkReaderAssigned 测试用。
/// [_FakeScrollbackLinkRunner] 仅用于确认提前 return、总是 throw，
/// 因此不能使用）。
class _WorkingScrollbackLinkRunner implements HerdrScrollbackLinkHelperRunner {
  int calls = 0;

  @override
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  }) async {
    calls++;
    return ScrollbackLinksResult(
      windows: [
        for (final offset in offsetsFromBottom)
          ScrollbackLinkWindow(
            requestedOffset: offset,
            actualOffset: offset,
            hyperlinks: PaneHyperlinks(frameWidth: cols, frameHeight: 0),
          ),
      ],
      restore: ScrollbackLinkRestore.exact,
    );
  }
}

class _FakeScrollbackLinkRunner implements HerdrScrollbackLinkHelperRunner {
  int calls = 0;

  @override
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  }) {
    calls++;
    throw UnimplementedError('该测试中不应被调用');
  }
}
