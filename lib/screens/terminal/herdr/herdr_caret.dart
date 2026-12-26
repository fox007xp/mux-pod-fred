import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../providers/ssh_provider.dart' show sshProvider;
import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/herdr/caret/herdr_caret_helper_installer.dart';
import '../../../services/herdr/caret/herdr_caret_helper_manager.dart';
import '../../../services/herdr/caret/herdr_caret_helper_manifest.dart';
import '../../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../../services/herdr/caret/herdr_caret_ssh.dart';
import '../../../services/herdr/herdr_adapter.dart';
import '../../../services/herdr/herdr_models.dart';
import '../../../services/herdr/herdr_pane_frame_reader.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import '../../../services/ssh/ssh_client.dart';
import 'herdr_caret_host.dart';
import 'herdr_link_composer.dart';

export 'herdr_caret_host.dart';

/// caret reader / frame reader / status / executablePath 的组合工厂。
class HerdrCaretComposer {
  HerdrCaretComposer(this._host);

  final HerdrCaretHost _host;

  /// 负责普通链接与滚动链接准备的协作类。不持有部署确认、status、
  /// frame reader 的共享状态，而是把本类的方法以回调形式传出去。
  late final HerdrLinkComposer _links = HerdrLinkComposer(
    host: _host,
    ensureInstaller: ensureInstaller,
    readStatus: readStatus,
    logCaretState: logCaretState,
    buildFrameReader: buildFrameReader,
  );

  /// [ensureStatus] 做 single-flight 用的 in-flight future。
  Future<HerdrStatus>? _statusInFlight;

  /// [ensureInstaller] 的 memo 与 single-flight 用的 in-flight future
  /// （caret 与两个链接读取共用 1 个实例，部署确认的 SSH
  /// 执行（uname、sha256sum 等）不会按功能重复）。
  ///
  /// memo 以连接为单位。用 `_installerSshClient` /
  /// `_installerInFlightSshClient` 记录关联的 [SshClient]，
  /// 调用 [ensureInstaller] 时若与当时的 client 不是 `identical`
  /// 就重新创建（重连后换成新的 [SshClient] 时，如果 memo 仍握着旧的
  /// client，helper 部署确认就会在已断开的 client 上执行
  /// 并持续失败。caret 原本就是每次重连都重建 installer）。
  HerdrCaretInstaller? _installer;
  SshClient? _installerSshClient;
  Future<HerdrCaretInstaller>? _installerInFlight;
  SshClient? _installerInFlightSshClient;

  /// 在设置开关约束下解析注入的 reader（测试用）。
  ///
  /// 设置关闭 / 光标显示关闭时返回 null（不调用、无副作用）。
  HerdrCaretSnapshotReader? resolveInjected() {
    final settings = _host.ref.read(settingsProvider);
    if (!settings.experimentalHerdrCaretPositionEnabled ||
        !settings.showTerminalCursor) {
      return null;
    }
    return _host.injectedReader;
  }

  /// 在设置开关约束下解析注入的 hyperlink reader（测试用）。
  /// 主体在 [HerdrLinkComposer.resolveInjectedHyperlink]。
  HerdrHyperlinkReader? resolveInjectedHyperlink() =>
      _links.resolveInjectedHyperlink();

  /// 构建合成当前 caret reader 的 herdr frame reader。
  ///
  /// 每次替换 caret reader（production 构建完成、设置变化、重连）时
  /// 调用，并反映到轮询循环使用的 frame reader 上。
  HerdrPaneFrameReader buildFrameReader() {
    final adapter = _host.frameAdapter;
    final cache = _host.snapshotCache;
    assert(adapter != null && cache != null, 'herdr frame reader 构造时必须提供');
    return HerdrPaneFrameReader(
      adapter!,
      HerdrPaneLayoutResolver(cache!),
      caretReader: _host.caretReader,
      hyperlinkReader: _host.hyperlinkReader,
    );
  }

  /// caret reader 的 enabled 开关（设置开启 && 光标显示开启）。
  bool isEnabled() =>
      !_host.isDisposed &&
      _host.ref.read(settingsProvider).experimentalHerdrCaretPositionEnabled &&
      _host.ref.read(settingsProvider).showTerminalCursor;

  /// 当前 herdr server status（protocol / socket）。未获取（null）时用默认值。
  HerdrStatus readStatus() => _host.caretStatus ?? const HerdrStatus();

  /// caret 构建相关的状态分类日志（只有原因字符串，不含敏感信息）。
  void logCaretState(String state, String reason) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] $state: $reason');
    }
  }

  /// 获取并缓存 `herdr status --json`。失败时保持 caret 关闭继续运行。
  ///
  /// 失败时不缓存（[_host.caretStatus] 保持未设置）。与既有的
  /// best-effort 约定一致，下次调用时会重新获取
  /// （这个 catch 块不缓存失败）。
  Future<void> refreshStatus(SshClient sshClient) async {
    try {
      final status = await HerdrAdapter(sshClient).status();
      if (_host.isDisposed) return;
      // 获取过程中若发生重连（client 被替换），不要把旧 client 的
      // status 写回去。
      if (!identical(_host.ref.read(sshProvider.notifier).client, sshClient)) {
        return;
      }
      _host.caretStatus = status;
    } catch (_) {
      logCaretState('unsupported', 'status fetch failed');
    }
  }

  /// 用 single-flight 可靠地获取 Herdr status（herdr OSC 8
  /// 超链接实验功能）。
  ///
  /// 无论从 caret、hyperlinks、scrollback-links 哪个功能调用都共用
  /// （未获取时就地获取一次的 single-flight）。已获取则立即返回，获取中则并入。
  /// 获取失败时返回 [readStatus] 的默认值（`const HerdrStatus()`）
  /// （与 caret 既有的 `refreshStatus` 同样是 best-effort 约定，不 throw）。
  Future<HerdrStatus> ensureStatus(SshClient sshClient) {
    final current = _host.caretStatus;
    if (current != null) return Future.value(current);
    final inFlight = _statusInFlight;
    if (inFlight != null) return inFlight;
    final future = _fetchStatus(sshClient);
    _statusInFlight = future;
    future.whenComplete(() {
      if (identical(_statusInFlight, future)) _statusInFlight = null;
    });
    return future;
  }

  Future<HerdrStatus> _fetchStatus(SshClient sshClient) async {
    await refreshStatus(sshClient);
    return readStatus();
  }

  /// 用 single-flight 可靠地获取 helper installer
  /// （caret 与两个链接读取共用 1 个实例，部署确认的 SSH
  /// 执行（uname、sha256sum 等）不会按功能重复）。
  ///
  /// 已构建（同一 [SshClient]）则立即返回，构建中（同一 client）则
  /// 并入。client 变了（重连）就重建。失败时不做 memo
  /// （下次请求可重试。[HerdrCaretInstaller] 自身的构造
  /// 函数不调用 SSH，因此这里通常不会失败）。
  Future<HerdrCaretInstaller> ensureInstaller(
    SshClient sshClient,
    HerdrCaretHelperManifest manifest,
  ) {
    final current = _installer;
    if (current != null && identical(_installerSshClient, sshClient)) {
      return Future.value(current);
    }
    final inFlight = _installerInFlight;
    if (inFlight != null && identical(_installerInFlightSshClient, sshClient)) {
      return inFlight;
    }
    // 不使用 `Future(() {...})`（基于 Timer.run 的宏任务）。
    // 在 testWidgets 的 FakeAsync 环境中，宏任务必须显式推进时间
    // 才会触发，否则 await 会挂住（实测: 超过 300 秒也不完成）。
    // 改成 async 函数（基于微任务），就能和 ensureStatus/
    // _fetchStatus 一样自动完成。
    final future = _buildInstaller(sshClient, manifest);
    _installerInFlight = future;
    _installerInFlightSshClient = sshClient;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_installerInFlight, future)) {
          _installerInFlight = null;
          _installerInFlightSshClient = null;
        }
      },
    );
    return future;
  }

  Future<HerdrCaretInstaller> _buildInstaller(
    SshClient sshClient,
    HerdrCaretHelperManifest manifest,
  ) async {
    final installer = HerdrCaretInstaller(
      ssh: sshClient,
      manifest: manifest,
      sshRunner: HerdrCaretSshRunner(sshClient),
    );
    _installer = installer;
    _installerSshClient = sshClient;
    return installer;
  }

  /// hyperlink reader 的 enabled 开关。主体在 [HerdrLinkComposer.isHyperlinkEnabled]。
  bool isHyperlinkEnabled() => _links.isHyperlinkEnabled();

  /// 异步构建 production 的普通显示超链接 reader。
  /// 主体在 [HerdrLinkComposer.setupHyperlinkProduction]。
  Future<void> setupHyperlinkProduction(SshClient sshClient) =>
      _links.setupHyperlinkProduction(sshClient);

  /// 在设置开关约束下解析注入的 scrollback-links helper runner（测试用）。
  /// 主体在 [HerdrLinkComposer.resolveInjectedScrollbackLinkRunner]。
  HerdrScrollbackLinkHelperRunner? resolveInjectedScrollbackLinkRunner() =>
      _links.resolveInjectedScrollbackLinkRunner();

  /// 滚动模式下当前的目标 pane。主体在
  /// [HerdrLinkComposer.currentScrollbackLinkPane]。
  HerdrScrollbackLinkCurrentPane? currentScrollbackLinkPane() =>
      _links.currentScrollbackLinkPane();

  /// 由 [runner] 构建 [HerdrScrollbackLinkReader]。主体在
  /// [HerdrLinkComposer.buildScrollbackLinkReader]。
  HerdrScrollbackLinkReader buildScrollbackLinkReader(
    HerdrScrollbackLinkHelperRunner runner,
  ) => _links.buildScrollbackLinkReader(runner);

  /// 由 root 的 viewport 确定接线调用。主体在
  /// [HerdrLinkComposer.notifyViewportSettled]。
  void notifyViewportSettled(
    ({Object? identity, int generation}) snapshotIdentity,
    int lineCount,
    ({int top, int bottom}) visibleRange,
  ) => _links.notifyViewportSettled(snapshotIdentity, lineCount, visibleRange);

  /// 在赋值 reader 之后立即调用。主体在
  /// [HerdrLinkComposer.onScrollbackLinkReaderAssigned]。
  void onScrollbackLinkReaderAssigned() =>
      _links.onScrollbackLinkReaderAssigned();

  /// 引擎重建时丢弃持有的 viewport 确定参数。主体在
  /// [HerdrLinkComposer.clearPendingViewportSettle]。
  void clearPendingViewportSettle() => _links.clearPendingViewportSettle();

  /// 异步构建 production 的滚动模式链接读取。
  /// 主体在 [HerdrLinkComposer.setupScrollbackLinkReader]。
  Future<void> setupScrollbackLinkReader(SshClient sshClient) =>
      _links.setupScrollbackLinkReader(sshClient);

  /// 异步构建 production 的 herdr caret reader。
  ///
  /// - 设置关闭 / 光标显示关闭期间不做任何事（wire 调用 0 次）。
  /// - manifest 读取失败等情况下不带 caret 继续。await 过程中若发生重连（cache 替换）
  ///   则丢弃构建结果。
  Future<void> setupProduction(SshClient sshClient) async {
    if (_host.injectedReader != null) return;
    final cache = _host.snapshotCache;
    if (cache == null || _host.isDisposed) return;

    final settings = _host.ref.read(settingsProvider);
    if (!settings.experimentalHerdrCaretPositionEnabled ||
        !settings.showTerminalCursor) {
      return;
    }

    HerdrCaretHelperManifest? manifest;
    try {
      manifest = await HerdrCaretHelperManifest.load();
    } catch (_) {
      logCaretState('unsupported', 'manifest load failed');
      return;
    }
    if (_host.isDisposed) return;
    if (!identical(_host.snapshotCache, cache)) return;

    try {
      final installer = await ensureInstaller(sshClient, manifest);
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      final manager = HerdrCaretHelperManager(
        ssh: sshClient,
        manifest: manifest,
        installer: installer,
      );
      final reader = HerdrCaretHelperSnapshotReader(
        runner: manager,
        statusProvider: readStatus,
        cacheProvider: () => _host.snapshotCache,
        enabled: isEnabled,
      );
      if (_host.isDisposed || !identical(_host.snapshotCache, cache)) return;
      _host.caretReader = reader;
      _host.setFrameReader(buildFrameReader());
      // 走 ensureStatus: hyperlinks
      // 侧也经过同一个 single-flight，两者都开启时 `herdr status` 的
      // SSH 执行也合并为 1 次（直接调用 `refreshStatus` 则不会并入）。
      unawaited(ensureStatus(sshClient));
    } catch (_) {
      _host.caretReader = null;
    }
  }

  /// 设置或光标显示变化时重新构建 caret reader。
  ///
  /// - 切换到关闭: 丢弃持有的 caret 并移除 reader。
  /// - 切换到开启: 若有注入的 reader 则插入它，否则恢复 production
  ///   构建。
  void reconfigure() {
    if (!_host.isMounted || _host.isDisposed) return;
    if (_host.backendKind != MultiplexerBackendKind.herdr) return;
    final sshClient = _host.ref.read(sshProvider.notifier).client;
    final settings = _host.ref.read(settingsProvider);
    final enabled =
        settings.experimentalHerdrCaretPositionEnabled &&
        settings.showTerminalCursor;

    if (!enabled) {
      if (_host.caretReader != null) {
        _host.caretReader = null;
        _host.clearViewCaret();
        if (_host.frameAdapter != null && _host.snapshotCache != null) {
          _host.setFrameReader(buildFrameReader());
        }
      }
      return;
    }

    if (sshClient == null) return;
    if (_host.injectedReader != null) {
      _host.caretReader = _host.injectedReader;
      _host.setFrameReader(buildFrameReader());
      return;
    }
    unawaited(setupProduction(sshClient));
  }

  /// 为启动 hidden herdr TUI 的命令对 executablePath 做 POSIX shell quote。
  ///
  /// 若连接设置（[SshClient.userExecutablePath]）为空则用 `herdr`（依赖 PATH）。
  /// SSH exec 经由远程 shell，因此含空格或单引号的
  /// 路径也能安全传入。
  String executablePath(SshClient sshClient) {
    final raw = sshClient.userExecutablePath?.trim();
    final path = (raw == null || raw.isEmpty) ? 'herdr' : raw;
    return "'${path.replaceAll("'", r"'\''")}'";
  }
}
