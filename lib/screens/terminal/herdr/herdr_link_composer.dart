/// herdr OSC 8 超链接（普通显示的链接和滚动模式的链接）
/// 负责读取准备的协作类（由 [HerdrCaretComposer] 创建并委托）。
///
/// helper 的部署确认（[ensureInstaller]）、herdr status、frame reader 的
/// 重建，都通过接收到的回调去调用 [HerdrCaretComposer] 持有的共享状态，
/// 本类自身不持有部署确认的状态。
library;

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../services/herdr/caret/herdr_caret_helper_installer.dart';
import '../../../services/herdr/caret/herdr_caret_helper_manifest.dart';
import '../../../services/herdr/herdr_models.dart';
import '../../../services/herdr/herdr_pane_frame_reader.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_helper_manager.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import '../../../services/ssh/ssh_client.dart';
import 'herdr_caret_host.dart';

/// 负责普通显示的超链接 reader 和滚动模式链接 reader 的
/// 设置开关、构建、viewport 确定的保存。
class HerdrLinkComposer {
  HerdrLinkComposer({
    required HerdrCaretHost host,
    required this.ensureInstaller,
    required this.readStatus,
    required this.logCaretState,
    required this.buildFrameReader,
  }) : _host = host;

  final HerdrCaretHost _host;

  /// 与 [HerdrCaretComposer.ensureInstaller] 相同（部署确认的共享状态由对方持有）。
  final Future<HerdrCaretInstaller> Function(
    SshClient sshClient,
    HerdrCaretHelperManifest manifest,
  )
  ensureInstaller;

  /// 与 [HerdrCaretComposer.readStatus] 相同。
  final HerdrStatus Function() readStatus;

  /// 与 [HerdrCaretComposer.logCaretState] 相同。
  final void Function(String state, String reason) logCaretState;

  /// 与 [HerdrCaretComposer.buildFrameReader] 相同。
  final HerdrPaneFrameReader Function() buildFrameReader;

  /// 最近的 viewport 确定参数（herdr OSC 8 超链接实验功能）。
  /// 在 [setupScrollbackLinkReader] 读取 manifest 期间（await 中）
  /// 到达的 [notifyViewportSettled] 会因为 reader 尚未赋值
  /// 而被 `_host.scrollbackLinkReader?.` 丢弃。这里保存最近的
  /// 参数，等 reader 赋值完成时由 [onScrollbackLinkReaderAssigned]
  /// 只重发一次。
  ({
    ({Object? identity, int generation}) snapshotIdentity,
    int lineCount,
    ({int top, int bottom}) visibleRange,
  })?
  _pendingViewportSettle;

  /// 带设置开关地解析注入的 hyperlink reader（测试用）（herdr OSC
  /// 8 超链接实验功能）。
  ///
  /// 设置关闭时返回 null（不调用、无副作用）。与 caret 不同，
  /// 与光标显示设置无关（与 [isHyperlinkEnabled] 同一个开关）。
  HerdrHyperlinkReader? resolveInjectedHyperlink() {
    if (!_host.ref.read(settingsProvider).experimentalHerdrHyperlinksEnabled) {
      return null;
    }
    return _host.injectedHyperlinkReader;
  }

  /// hyperlink reader 的 enabled 开关（仅设置开启时。与 caret 的光标
  /// 显示设置没有对应项）。
  bool isHyperlinkEnabled() =>
      !_host.isDisposed &&
      _host.ref.read(settingsProvider).experimentalHerdrHyperlinksEnabled;

  /// 异步构建 production 的普通显示超链接 reader。
  ///
  /// - 设置关闭期间什么都不做（wire 调用 0 次）。
  /// - manifest 读取失败等情况下继续运行，只是不带 hyperlink reader。await 期间
  ///   若发生重连（cache 被替换），则丢弃构建结果。
  /// - installer 通过 [ensureInstaller] 与 caret 共享。
  Future<void> setupHyperlinkProduction(SshClient sshClient) async {
    if (_host.injectedHyperlinkReader != null) return;
    final cache = _host.snapshotCache;
    if (cache == null || _host.isDisposed) return;

    if (!_host.ref.read(settingsProvider).experimentalHerdrHyperlinksEnabled) {
      return;
    }

    HerdrCaretHelperManifest? manifest;
    try {
      manifest = await HerdrCaretHelperManifest.load();
    } catch (_) {
      logCaretState('unsupported', 'hyperlink manifest load failed');
      return;
    }
    if (_host.isDisposed) return;
    if (!identical(_host.snapshotCache, cache)) return;

    try {
      final installer = await ensureInstaller(sshClient, manifest);
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      final manager = HerdrHyperlinkHelperManager(
        ssh: sshClient,
        manifest: manifest,
        installer: installer,
      );
      final reader = HerdrHyperlinkHelperReader(
        runner: manager,
        statusProvider: readStatus,
        cacheProvider: () => _host.snapshotCache,
        enabled: isHyperlinkEnabled,
      );
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      _host.hyperlinkReader = reader;
      _host.setFrameReader(buildFrameReader());
    } catch (_) {
      // 若这个 await 期间发生了新的 engine 重建（cache 替换），
      // 就要避免失败的旧调用把新 reader 置为 null
      // （到达路径未确认，属于防御性处理）。
      if (identical(_host.snapshotCache, cache)) {
        _host.hyperlinkReader = null;
      }
    }
  }

  /// 带设置开关地解析注入的 scrollback-links helper runner（测试用）。
  /// 与 [resolveInjectedHyperlink] 同一个开关。
  ///
  /// 与 caret/hyperlinks 不同，被注入的只有 SSH 边界（
  /// [HerdrScrollbackLinkHelperRunner]），reader 本体
  /// （[HerdrScrollbackLinkReader]）用 [buildScrollbackLinkReader] 构建与生产相同的实现
  /// （这是刻意的差异，好让测试也能原样验证 root 接线、世代守卫、debounce 等
  /// 生产逻辑）。
  HerdrScrollbackLinkHelperRunner? resolveInjectedScrollbackLinkRunner() {
    if (!_host.ref.read(settingsProvider).experimentalHerdrHyperlinksEnabled) {
      return null;
    }
    return _host.injectedScrollbackLinkHelperRunner;
  }

  /// 滚动模式下当前的目标 pane（把 cols/rows 的来源集中到一处）。
  /// 原样传给
  /// [HerdrScrollbackLinkReader.currentPane]。
  ///
  /// 与 [HerdrPaneLayoutResolver.resolve] 同样解析 rect/zoomed/area，但
  /// [HerdrScrollbackLinkReader] 的 `currentPane` 是同步契约，因此不用带 TTL
  /// 管理的 [HerdrSnapshotCache.get]，而是用最近一次已获取的
  /// [HerdrSnapshotCache.cachedSnapshot]（诊断用的同步快照）。
  /// rows 的来源集中在这里一处
  /// （需要改动时只改这里）。
  HerdrScrollbackLinkCurrentPane? currentScrollbackLinkPane() {
    final paneId = _host.currentPaneId;
    if (paneId == null) return null;
    final snapshot = _host.snapshotCache?.cachedSnapshot;
    if (snapshot == null) return null;
    for (final layout in snapshot.layouts) {
      final rect = layout.rectFor(paneId);
      if (rect != null) {
        final size = layout.zoomed ? layout.area : rect;
        // v0.7.5 在 client 从未 attach 期间，rect/area
        // 都是 0。用 0 尺寸调用 helper
        // 会变成 cols/rows=0 的执行，因此按无 pane 处理。
        if (size.width == 0 || size.height == 0) return null;
        // viewportRows（scroll.viewport_rows）按原值传递。
        // 0 以下和缺失的处理交给 _computeOffsets 侧的
        // 回退判断。
        return (
          paneId: paneId,
          cols: size.width,
          rows: size.height,
          viewportRows: snapshot.paneFor(paneId)?.viewportRows,
        );
      }
    }
    return null;
  }

  /// 用 [runner] 和 host 的回调构建 [HerdrScrollbackLinkReader]。
  /// 注入和 production 两种路径都会调用（只有 runner
  /// 不同）。
  HerdrScrollbackLinkReader buildScrollbackLinkReader(
    HerdrScrollbackLinkHelperRunner runner,
  ) {
    return HerdrScrollbackLinkReader(
      runner: runner,
      cache: _host.scrollbackLinkCache!,
      status: readStatus,
      currentPane: currentScrollbackLinkPane,
      bodyLinesFor: _host.bodyLinesFor,
      onUpdated: _host.notifyScrollbackLinksUpdated,
      isActive: _host.isActive,
      currentSnapshotIdentity: _host.currentSnapshotIdentity,
      clock: _host.scrollbackLinkClock,
    );
  }

  /// 由 root（[TerminalScreenAdapter]）的 viewport 确定接线调用
  /// （herdr OSC 8 超链接实验功能）。
  ///
  /// reader 已赋值时直接转发（与原来一致）。reader 未赋值
  /// （[setupScrollbackLinkReader] 正在读取 manifest）时也不丢弃，
  /// 而是保存最近的参数，由 [onScrollbackLinkReaderAssigned] 只重发一次。
  void notifyViewportSettled(
    ({Object? identity, int generation}) snapshotIdentity,
    int lineCount,
    ({int top, int bottom}) visibleRange,
  ) {
    _pendingViewportSettle = (
      snapshotIdentity: snapshotIdentity,
      lineCount: lineCount,
      visibleRange: visibleRange,
    );
    _host.scrollbackLinkReader?.onViewportSettled(
      snapshotIdentity,
      lineCount,
      visibleRange,
    );
  }

  /// 在赋值给 [_host.scrollbackLinkReader] 之后立即调用（herdr OSC 8
  /// 超链接实验功能。[setupScrollbackLinkReader] 的成功
  /// 路径和注入 runner 的同步赋值路径都会调用）。
  ///
  /// 如果 [notifyViewportSettled] 在 reader 未赋值期间保存过最近的参数，
  /// 且当前仍处于 select 模式（既没退出 select、也没因 engine 重建
  /// 让 resetTerminalMode 先跑过），就只重发
  /// 一次给 reader。
  void onScrollbackLinkReaderAssigned() {
    final pending = _pendingViewportSettle;
    if (pending == null) return;
    final reader = _host.scrollbackLinkReader;
    if (reader == null || !_host.isSelectModeActive()) return;
    _pendingViewportSettle = null;
    reader.onViewportSettled(
      pending.snapshotIdentity,
      pending.lineCount,
      pending.visibleRange,
    );
  }

  /// engine 重建时，不把旧的 viewport 确定参数发给新 reader
  /// （herdr OSC 8 超链接实验功能）。
  /// 与 `HerdrController._rebuildHerdrEngine` 里 scrollbackLinkReader
  /// 的 dispose/置 null 在同一处调用。
  void clearPendingViewportSettle() {
    _pendingViewportSettle = null;
  }

  /// 异步构建 production 的滚动模式链接读取。
  ///
  /// - 设置关闭期间什么都不做（wire 调用 0 次）。
  /// - manifest 读取失败等情况下继续运行，只是不带 reader。await 期间若发生重连（cache
  ///   被替换），则丢弃构建结果。
  /// - installer 通过 [ensureInstaller] 与 caret/hyperlinks 共享。
  Future<void> setupScrollbackLinkReader(SshClient sshClient) async {
    if (_host.injectedScrollbackLinkHelperRunner != null) return;
    final cache = _host.snapshotCache;
    if (cache == null || _host.isDisposed) return;

    if (!_host.ref.read(settingsProvider).experimentalHerdrHyperlinksEnabled) {
      return;
    }

    HerdrCaretHelperManifest? manifest;
    try {
      manifest = await HerdrCaretHelperManifest.load();
    } catch (_) {
      logCaretState('unsupported', 'scrollback link manifest load failed');
      return;
    }
    if (_host.isDisposed) return;
    if (!identical(_host.snapshotCache, cache)) return;

    try {
      final installer = await ensureInstaller(sshClient, manifest);
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      final manager = HerdrScrollbackLinkHelperManager(
        ssh: sshClient,
        manifest: manifest,
        installer: installer,
      );
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      _host.scrollbackLinkReader = buildScrollbackLinkReader(manager);
      // 把赋值完成前到达的 viewport 确定只重发一次。
      onScrollbackLinkReaderAssigned();
    } catch (_) {
      // 若这个 await 期间发生了新的 engine 重建（cache 替换），
      // 就要避免失败的旧调用把新 reader 置为 null
      // （到达路径未确认，属于防御性处理）。
      if (identical(_host.snapshotCache, cache)) {
        _host.scrollbackLinkReader = null;
      }
    }
  }
}
