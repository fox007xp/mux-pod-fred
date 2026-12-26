// P4：terminal_screen.dart（兼容层 shim + root State，仲裁方案 §2 限定范围）。
//
// 仅负责公开 API 的 re-export（单一路径，仲裁 §7）与 root State 的「键值、生命周期、
// dispose P0-P9 统筹、测试钩子转发、build 组装」。状态与底层
// 逻辑由 session（SessionRuntimeController 等）/ herdr（HerdrController）/
// view-input（TerminalInputCoordinator）持有，[TerminalScreenAdapter]
// （terminal_root_bindings.dart）负责 port 实现与协作者创建。
//
// import 路径保持不变（24 个测试 + 4 处 lib 调用方）。不修改 `test/` 任何内容。
// ignore_for_file: invalid_use_of_visible_for_testing_member
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// 公开 API 的 re-export（仅从 shim 单一路径导出，禁止其它处重复定义）。
export 'download_snackbar_display.dart'
    show DownloadSnackBarDisplay, downloadSnackBarDisplay;
export 'herdr/herdr_types.dart' show HerdrSyncTargetPolicy;
export 'input/terminal_input_mode.dart' show ScrollModeSource;
export 'input_dialog_content.dart' show buildInputDialogContentForTesting;

import 'herdr/herdr_types.dart' show HerdrSyncTargetPolicy;

import '../../l10n/l10n_ext.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_provider.dart';
import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/pane_content_reader.dart';
import '../../services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import '../../services/backend/domain/pane_writer.dart';
import '../../services/backend/domain/wheel_encoder.dart' show ScrollSendKind;
import '../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../services/herdr/hyperlink/herdr_hyperlink_alignment.dart'
    show HerdrHyperlinkRange;
import '../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import '../../services/tmux/commands/layout.dart' show SplitDirection;
import '../../services/tmux/pane_navigator.dart' show SwipeDirection;
import '../../services/terminal/tmux_key_display.dart' show KeyOverlayPosition;
import '../../widgets/scroll_to_bottom_button.dart'
    show ScrollToBottomButtonState;
import '../settings/settings_screen.dart' show SettingsScreen;
import 'input/terminal_input_mode.dart' show ScrollModeSource;
import 'selector_launch.dart' show SelectorLaunchActions;
import 'selector_sheet.dart' show SelectorContext;
import 'terminal_reconnect_panel.dart' show TerminalReconnectPanel;
import 'terminal_screen_access_impl.dart' show TerminalScreenAccessImpl;
import 'terminal_menu.dart' show TerminalMenu;
import 'terminal_root_bindings.dart' show TerminalScreenAdapter;
import 'terminal_view_shell.dart' show TerminalViewShell;
import 'widgets/ansi_terminal_model.dart' show TerminalMode;
import 'widgets/ansi_text_view.dart' show AnsiTextViewState;

/// 终端页面（公开 API，构造参数与原 HEAD 一致）。
class TerminalScreen extends ConsumerStatefulWidget {
  // inventory: LEGACY-0063
  final String connectionId;
  // inventory: LEGACY-0064
  final String? sessionName;

  // inventory: TERM-SCREEN-007
  /// 会话 ID（tmux: `"$0"` / herdr: `"w3"`）。
  final String? sessionId;

  // inventory: LEGACY-0065
  final int? lastWindowIndex;
  // inventory: LEGACY-0066
  final String? lastPaneId;
  // inventory: LEGACY-0067
  final String? deepLinkWindowName;
  // inventory: LEGACY-0068
  final int? deepLinkPaneIndex;

  // inventory: TERM-SCREEN-004
  final PaneContentReader? paneContentReader;

  // inventory: TERM-SCREEN-006
  final String? initialPaneId;

  /// 测试用：herdr snapshot cache 的时钟源。
  final DateTime Function()? herdrCacheClock;

  /// 测试用：注入 herdr caret snapshot reader。
  final HerdrCaretSnapshotReader? herdrCaretReader;

  /// 测试用：注入普通显示的超链接 reader（herdr OSC 8 超链接实验功能）。
  /// 与 [herdrCaretReader] 走同一路径（生产环境为 null）。
  final HerdrHyperlinkReader? herdrHyperlinkReader;

  /// 测试用：注入滚动模式链接读取的 SSH 边界（helper runner）
  /// （herdr OSC 8 超链接实验功能），与 [herdrCaretReader] 同路径
  /// 相同（生产环境为 null）。[herdrCaretReader]/[herdrHyperlinkReader] 注入的是
  /// reader 实例本身，而这里仅替换 SSH 边界，reader 实例
  /// （`HerdrScrollbackLinkReader`）运行的仍是与生产一致的实现。
  final HerdrScrollbackLinkHelperRunner? herdrScrollbackLinkHelperRunner;

  const TerminalScreen({
    super.key,
    required this.connectionId,
    this.sessionName,
    this.sessionId,
    this.lastWindowIndex,
    this.lastPaneId,
    this.deepLinkWindowName,
    this.deepLinkPaneIndex,
    this.paneContentReader,
    this.initialPaneId,
    this.herdrCacheClock,
    this.herdrCaretReader,
    this.herdrHyperlinkReader,
    this.herdrScrollbackLinkHelperRunner,
  });

  @override
  // inventory: LEGACY-0069
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

/// 根 State（仲裁方案 §2 限定范围）：仅包含 keys / 订阅 / 生命周期 /
/// dispose P0-P9 统筹 / 测试钩子转发 / build 组装。
class _TerminalScreenState extends ConsumerState<TerminalScreen>
    with WidgetsBindingObserver {
  // ---- 键值与根节点持有的展示状态 ----
  final _ansiTextViewKey = GlobalKey<AnsiTextViewState>();
  final _scrollToBottomKey = GlobalKey<ScrollToBottomButtonState>();
  final _terminalScrollController = ScrollController();

  /// 点击终端时请求直接输入框焦点（每次点击递增，由特殊键栏监听）。
  final ValueNotifier<int> _directInputFocusRequests = ValueNotifier<int>(0);
  bool _isDisposed = false;

  /// 长按滑动提示的"已显示"标记（本次运行内）与持久化键（跨启动）。
  static const String _copyHintShownKey = 'terminal_long_press_hint_shown';
  bool _copyHintShown = false;

  /// #125 断线 UX（通信错误面板、重连详情面板）的状态持有者。
  late final TerminalReconnectPanel _reconnectUi = TerminalReconnectPanel(
    markNeedsBuild: () => setState(() {}),
    contextOf: () => context,
    isDisposed: () => !mounted || _isDisposed,
  );

  /// 传给适配器的访问器（从根节点提取，仅含值读取）。
  late final TerminalScreenAccessImpl _access = TerminalScreenAccessImpl(
    ref: ref,
    connectionId: widget.connectionId,
    sessionNameOf: () => widget.sessionName,
    sessionIdOf: () => widget.sessionId,
    lastWindowIndexOf: () => widget.lastWindowIndex,
    lastPaneIdOf: () => widget.lastPaneId,
    deepLinkWindowNameOf: () => widget.deepLinkWindowName,
    deepLinkPaneIndexOf: () => widget.deepLinkPaneIndex,
    initialPaneIdOf: () => widget.initialPaneId,
    injectedPaneContentReaderOf: () => widget.paneContentReader,
    herdrCacheClockOf: () => widget.herdrCacheClock,
    herdrCaretReaderOf: () => widget.herdrCaretReader,
    herdrHyperlinkReaderOf: () => widget.herdrHyperlinkReader,
    herdrScrollbackLinkHelperRunnerOf: () =>
        widget.herdrScrollbackLinkHelperRunner,
    contextOf: () => context,
    isMountedFn: () => mounted,
    isDisposedFn: () => _isDisposed,
    markNeedsBuildFn: () => setState(() {}),
    ansiTextViewKey: _ansiTextViewKey,
    scrollToBottomKey: _scrollToBottomKey,
    reconnectUi: _reconnectUi,
  );

  /// 组装适配器（port 实现 + 协作者创建与销毁统筹）。
  late TerminalScreenAdapter _adapter;

  // ===================== 生命周期 =====================

  @override
  void initState() {
    super.initState();
    _isDisposed = false;
    WidgetsBinding.instance.addObserver(this);
    _adapter = TerminalScreenAdapter(_access);
    _adapter.initialize();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _adapter.runtime.isInBackground =
        lifecycle != null && lifecycle != AppLifecycleState.resumed;
    // 注册跟随滚动监听器（在 P9 中 detach，对应原 HEAD initState L809）。
    _adapter.input.scrollFollow.attach(_terminalScrollController);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _adapter.lifecycle.initPostFrame();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _adapter.lifecycle.resumePolling();
        break;
      case AppLifecycleState.inactive:
        // 短暂非激活（如通知栏下拉）：等待 600ms 宽限期后再安排恢复。
        _adapter.lifecycle.pausePolling();
        _adapter.resize.scheduleBackgroundRestore();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // 明确进入后台：不等宽限期，立即安排恢复（TERM-RESIZE-002）。
        _adapter.lifecycle.pausePolling();
        _adapter.resize.onBackgroundNow();
        break;
      case AppLifecycleState.detached:
        _adapter.lifecycle.pausePolling();
        _adapter.resize.onBackgroundNow();
        break;
    }
  }

  @override
  void didChangeMetrics() {
    // autoResize 的防抖与重新缩放统一收拢在会话层（SessionResizeFlow）。
    _adapter.resize.onMetricsChanged();
  }

  @override
  void deactivate() {
    // ref.read 在 deactivate 前调用是安全的（dispose 时已从元素树摘除）。
    final sshNotifier = ref.read(sshProvider.notifier);
    sshNotifier.onReconnectSuccess = null;
    sshNotifier.onDisconnectDetected = null;

    // 即使因 popUntil 等未经 `_disconnect()` 直接 pop 出栈，也要断开 SSH 连接。
    // 断开前将被调整过尺寸的窗口恢复为自动尺寸（尽力而为，与原 HEAD 一致）。
    final restore = _adapter.runtime.restoreResizedWindows;
    if (restore != null) {
      unawaited(
        restore().then((_) {
          if (sshNotifier.checkConnection()) {
            sshNotifier.disconnect();
          }
        }),
      );
    }
    super.deactivate();
  }

  @override
  void dispose() {
    // P0
    _isDisposed = true;
    _directInputFocusRequests.dispose();
    // P1 重置 herdr bridge（最优先、单独阶段执行）
    _adapter.disposeP1Bridge();
    // P2 removeObserver / Wakelock 解除
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    // P3 ProviderSubscription（root 4 + transfer 2）
    _adapter.disposeP3Subscriptions();
    // P4 轮询 / 会话树定时器
    _adapter.disposeP4Pollers();
    // P5 scrollSend / 键浮层定时器（view-input 与根节点展示用）
    _adapter.disposeP5InputTimers();
    // P6 autoResize / background
    _adapter.disposeP6ResizeTimers();
    // P7 将 herdr 缓存 / identity / 已解析目标置为 null
    _adapter.disposeP7Caches();
    // P8 notifier 群（view → herdrDisplay → herdrPaneIndicator → latency）
    _adapter.disposeP8Notifiers();
    // #125：重连详情面板定时器与倒计时
    _reconnectUi.dispose();
    // P9 ScrollController（listener 解除 → dispose）
    _adapter.disposeP9Detach();
    _terminalScrollController.dispose();
    super.dispose();
  }

  /// 首次长按滑动发方向键时提示一次：复制文字要去菜单里的"选择/复制文字"。
  Future<void> _maybeShowCopyHint() async {
    if (_copyHintShown) return;
    _copyHintShown = true;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_copyHintShownKey) ?? false) return;
    await prefs.setBool(_copyHintShownKey, true);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.termLongPressCopyHint)));
  }

  // ===================== 测试钩子转发 =====================
  @visibleForTesting
  void overrideScrollSendKindForTesting(ScrollSendKind? kind) =>
      _adapter.input.overrideScrollSendKindForTesting(kind);

  @visibleForTesting
  ScrollModeSource scrollModeSourceForTesting() =>
      _adapter.input.scrollModeSourceForTesting();

  @visibleForTesting
  bool hasBufferedUpdateForTesting() =>
      _adapter.input.hasBufferedUpdateForTesting();

  @visibleForTesting
  String bufferedContentForTesting() =>
      _adapter.input.bufferedContentForTesting();

  /// 选择模式下缓冲的超链接（herdr OSC 8 超链接实验功能）。
  /// 类型与 [bufferedContentForTesting] 相同。
  @visibleForTesting
  PaneHyperlinks? bufferedHyperlinksForTesting() =>
      _adapter.input.bufferedHyperlinksForTesting();

  /// 已应用到当前显示的超链接（herdr OSC 8 超链接实验功能）。
  /// 用于直接验证 poll → pendingHyperlinks → view 更新的结果。
  @visibleForTesting
  PaneHyperlinks? currentHyperlinksForTesting() =>
      _adapter.runtime.viewNotifier.value.hyperlinks;

  /// 用于验证展示视图（viewNotifier）更新次数的订阅钩子（herdr OSC 8
  /// 超链接实验功能：验证「正文与超链接均未变化的轮询不安排刷新」。
  /// 返回值为用于取消订阅的回调函数。
  /// 回调函数。
  @visibleForTesting
  VoidCallback watchViewForTesting(VoidCallback listener) {
    _adapter.runtime.viewNotifier.addListener(listener);
    return () => _adapter.runtime.viewNotifier.removeListener(listener);
  }

  /// 滚动模式链接缓存的内容（herdr OSC 8 超链接实验功能）。
  /// 用于验证 fake runner 的结果已写入 overlay 用缓存
  /// （或已通过 endSession/cancelPending 清空）。
  /// 是否已生效。
  @visibleForTesting
  Map<int, List<HerdrHyperlinkRange>> scrollbackLinksForTesting() =>
      _adapter.herdr.scrollbackLinkCache?.linksByBodyLine ?? const {};

  /// 实际传给 `HerdrScrollbackLinkReader.bodyLinesFor` 的值
  /// （herdr OSC 8 超链接实验功能）。
  /// 直接调用与 `terminal_root_bindings.dart` 中 `bodyLinesFor: () =>
  /// viewport.bodyLineTexts() ?? const []` 相同的表达式，以验证不是
  /// 始终传空列表也能通过的假绿测试（确实传入了真实正文）。
  /// 确实把真实正文传进去了。
  @visibleForTesting
  List<String> scrollbackLinkBodyLinesForTesting() =>
      _adapter.input.viewport.bodyLineTexts() ?? const [];

  /// 模拟 select 模式下的滚动结束（通过 [TerminalScrollFollowController]
  /// 的 `onScrollNotification` 轴向守卫的合成 `ScrollEndNotification`）
  /// （herdr OSC 8 超链接实验功能）。不做真实拖拽操作即可触发
  /// `onViewportSettled`，用于测试滚动模式的链接读取
  /// （与 `terminal_scroll_follow_controller_test.dart` 中的
  /// `syntheticVerticalScrollEnd` 采用相同手法）。
  /// `syntheticVerticalScrollEnd` 相同的技术手段）。
  @visibleForTesting
  void notifyViewportSettledForTesting(BuildContext context) {
    _adapter.input.scrollFollow.onScrollNotification(
      ScrollEndNotification(
        context: context,
        metrics: FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 1000,
          pixels: 500,
          viewportDimension: 400,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1.0,
        ),
      ),
    );
  }

  /// 修改真实滚动位置（herdr OSC 8 超链接实验功能）。
  /// [notifyViewportSettledForTesting] 读取的
  /// `viewport.visibleLineRange()` 按真实滚动位置计算而非合成通知的 metrics
  /// （见 `TerminalScrollFollowController._notifyViewportSettled`）。
  /// 因此，为避免「重复请求已拉取过的窗口被 `ScrollbackLinkCache.hasFetched`
  /// 拦截，无论接线是否正确都返回 0 次调用」的假绿结果，
  /// 必须在调用 [notifyViewportSettledForTesting] 前先改变实际滚动位置。
  /// （接续上句说明）。
  @visibleForTesting
  void jumpToLineFromTopForTesting(int lineIndex) =>
      _adapter.input.viewport.jumpToLineFromTop(lineIndex);

  @visibleForTesting
  bool canForTesting(PaneCapabilities required) =>
      _adapter.runtime.can(required);

  @visibleForTesting
  PaneCapabilities paneCapabilitiesForTesting() =>
      _adapter.runtime.paneWriter?.capabilities ?? const PaneCapabilities();

  @visibleForTesting
  void switchHerdrTargetForTesting(String paneId) =>
      _adapter.herdr.switchTargetForTesting(paneId);

  @visibleForTesting
  Future<bool> syncAfterHerdrMutationForTesting({
    String eventLabel = 'test mutation sync',
    HerdrSyncTargetPolicy policy = HerdrSyncTargetPolicy.preserveCurrent,
  }) => _adapter.herdr.syncAfterMutationForTesting(
    eventLabel: eventLabel,
    policy: policy,
  );

  @visibleForTesting
  Future<void> splitPaneForTesting(String paneId, SplitDirection direction) =>
      _adapter.mutations.splitPane(paneId, direction);

  @visibleForTesting
  Future<void> renameHerdrPaneForTesting(String paneId, String label) =>
      _adapter.herdr.renamePaneForTesting(paneId, label);

  @visibleForTesting
  Future<void> zoomHerdrPaneForTesting(String paneId) =>
      _adapter.herdr.zoomPaneForTesting(paneId);

  @visibleForTesting
  Future<void> createHerdrTabForTesting(
    String workspaceId, {
    String? label,
    bool? focus,
  }) => _adapter.herdr.createTabForTesting(
    workspaceId,
    label: label,
    focus: focus,
  );

  @visibleForTesting
  Future<void> renameHerdrTabForTesting(String tabId, String label) =>
      _adapter.herdr.renameTabForTesting(tabId, label);

  @visibleForTesting
  Future<void> closeHerdrTabForTesting(String tabId) =>
      _adapter.herdr.closeTabForTesting(tabId);

  @visibleForTesting
  Future<void> focusHerdrPaneDirectionForTesting(SwipeDirection direction) =>
      _adapter.herdr.focusPaneDirectionForTesting(direction);

  @visibleForTesting
  List<String> herdrSwitchEventsForTesting() =>
      _adapter.herdr.switchEventsForTesting();

  @visibleForTesting
  Future<void> loadHistoryForScrollForTesting({
    bool preservePosition = false,
  }) => _adapter.input.loadHistoryForScrollForTesting(
    preservePosition: preservePosition,
  );

  @visibleForTesting
  void sendSpecialKeyForTesting(String tmuxKey) =>
      _adapter.input.sendSpecialKeyForTesting(tmuxKey);

  // ===================== build（仅负责组装） =====================

  KeyOverlayPosition get _keyOverlayPosition {
    return switch (ref.read(settingsProvider).keyOverlayPosition) {
      'center' => KeyOverlayPosition.center,
      'belowHeader' => KeyOverlayPosition.belowHeader,
      _ => KeyOverlayPosition.aboveKeyboard,
    };
  }

  @override
  Widget build(BuildContext context) {
    final input = _adapter.input;
    final runtime = _adapter.runtime;
    final shell = TerminalViewShell(
      viewNotifier: runtime.viewNotifier,
      herdrDisplayNotifier: _adapter.herdr.displayNotifier,
      herdrPaneIndicatorNotifier: _adapter.herdr.indicatorNotifier,
      scrollbackLinkCache: _adapter.herdr.scrollbackLinkCache,
      currentScrollbackSnapshotIdentity:
          _adapter.input.scrollFollow.currentSnapshotIdentity,
      latencyNotifier: runtime.latencyNotifier,
      sshState: (runtime.sshState as SshState?) ?? const SshState(),
      isConnecting: runtime.isConnecting,
      connectionError: runtime.connectionError,
      queuedCount: input.queuedCount,
      backendKind: runtime.backendKind,
      sessionName: widget.sessionName,
      canSendText: runtime.canSendText,
      canSendSpecialKey: runtime.canSendSpecialKey,
      canFocusDirection: runtime.canFocusDirection,
      directInputEnabled: runtime.directInputEnabled,
      mode: input.mode,
      zoomScale: input.zoomScale,
      isZoomed: input.isZoomed,
      effectiveZoom: input.effectiveZoom,
      onExitToNormalMode: input.exitToNormalMode,
      terminalScrollController: _terminalScrollController,
      ansiTextViewKey: _ansiTextViewKey,
      scrollToBottomKey: _scrollToBottomKey,
      keyOverlayState: input.keyOverlayState,
      keyOverlayPosition: _keyOverlayPosition,
      onKeyInput: input.keyInputCallbackFor(),
      onScrollSendKeyInput: input.keyInputCallbackFor(),
      onKeyPressed: input.sendKeyWithOverlay,
      onSpecialKeyPressed: input.sendSpecialKeyWithOverlay,
      onZoomChanged: (scale) => setState(() => input.setZoomScale(scale)),
      onTerminalTap: () {
        _adapter.ports.showScrollToBottomButton();
        // 开启直接输入时，点击终端不能收起软键盘：在终端自身的 requestFocus
        // 之后立即将焦点交还输入框，恢复软键盘显示。
        if (runtime.directInputEnabled) _directInputFocusRequests.value++;
      },
      onArrowSwipe: (direction) {
        _maybeShowCopyHint();
        input.onArrowSwipe?.call(direction);
      },
      onScrollSendTicks: input.onScrollSendTicks,
      onTwoFingerSwipe: input.onTwoFingerSwipe,
      navigableDirections: input.navigableDirections,
      isBottomLock: input.isBottomLock,
      onBottomTap: input.scrollToBottomFollowing,
      onBottomLongPress: input.lockBottom,
      onScrollNotification: input.scrollFollow.onScrollNotification,
      tmuxActions: SelectorLaunchActions(
        contextOf: () {
          final tmux = ref.read(tmuxProvider);
          return SelectorContext(
            sessionName: tmux.activeSessionName,
            sessionId: tmux.activeSession?.id,
            windowIndex: tmux.activeWindowIndex,
            windowId: tmux.activeWindow?.id,
            paneId: tmux.activePaneId,
          );
        },
        onSelectSession: _adapter.mutations.selectSession,
        onSelectWindow: _adapter.mutations.selectWindow,
        onSelectPane: _adapter.mutations.selectPane,
        onSplitPane: (paneId, direction) =>
            _adapter.mutations.splitPane(paneId, direction),
        onResizePane: (pane) => _adapter.resize.handleResizePane(pane),
        onResizeWindow: (window) => _adapter.resize.handleResizeWindow(window),
        onConfirmKillWindow: _adapter.teardown.confirmAndKillWindow,
        onConfirmKillPane: _adapter.teardown.confirmAndKillPane,
        onRenameWindow: (session, window) =>
            _adapter.teardown.showRenameWindowDialog(session, window),
        onCreateWindow: (session) =>
            _adapter.mutations.showCreateWindowDialog(session),
        canTabCrud: runtime.can(const PaneCapabilities(tabCrud: true)),
        canResize: runtime.can(const PaneCapabilities(resize: true)),
        canRename: runtime.can(const PaneCapabilities(rename: true)),
        canClose: runtime.can(const PaneCapabilities(close: true)),
        canSplitPane: runtime.canSplitPane,
        isSafe: () => mounted && !_isDisposed,
        onSheetClosed: () => _adapter.ports.showScrollToBottomButton(),
      ),
      onHerdrWorkspaceTap: _adapter.herdr.showWorkspaceSelector,
      onHerdrTabTap: _adapter.herdr.showTabSelector,
      onHerdrPaneTap: _adapter.herdr.showPaneSelector,
      onHerdrPaneIndicatorTap: _adapter.herdr.showPaneSelector,
      onMenuOpen: () => TerminalMenu.show(
        context: context,
        mode: input.mode,
        isZoomed: input.isZoomed,
        effectiveZoom: input.effectiveZoom,
        onExitToNormalMode: input.exitToNormalMode,
        onEnterScrollSendMode: input.enterScrollSendMode,
        onEnterSelectMode: input.enterSelectMode,
        onResetZoom: () {
          ref.read(settingsProvider.notifier).setZoomFactor(1.0);
          _adapter.ports.resetZoom();
          setState(() => input.setZoomScale(1.0));
        },
        onOpenSettings: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
        onDisconnect: () =>
            _adapter.connection.showDisconnectConfirmation(context),
        onSheetClosed: () => _adapter.ports.showScrollToBottomButton(),
      ),
      onFileBrowser: () => _adapter.transfer.handleFileBrowser(),
      onRetryNow: () => ref.read(sshProvider.notifier).reconnectNow(),
      headerLink: _reconnectUi.headerLink,
      reconnectIndicatorKey: _reconnectUi.indicatorKey,
      reconnectCountdown: _reconnectUi.countdown.remaining,
      reconnectPanelVisible: _reconnectUi.panelVisible,
      reconnectArrowRight: _reconnectUi.arrowRight,
      onToggleReconnectPanel: _reconnectUi.togglePanel,
      commErrorPanelTitle: _reconnectUi.title,
      commErrorPanelBody: _reconnectUi.body,
      commErrorPanelDetail: _reconnectUi.detail,
      commErrorPanelExpanded: _reconnectUi.expanded,
      onToggleCommErrorExpanded: _reconnectUi.toggleExpanded,
      onRetryCommError: _reconnectUi.retry,
      onEditServerCommError: _reconnectUi.onEditServer,
      onCloseCommError: _reconnectUi.close,
      onClearQueue: input.clearInputQueue,
      onInputDialog: () => input.showInputDialog(context),
      onToggleDirectInput: () =>
          ref.read(settingsProvider.notifier).toggleDirectInput(),
      onImagePickRequested: () => _adapter.transfer.handleImageTransfer(),
      onCustomButtonEdit: (button) => input.editCustomButton(button, context),
      onManageCustomKeys: () => input.openCustomKeysScreen(context),
      directInputFocusRequests: _directInputFocusRequests,
    );
    // 选择/滚动发送模式下，返回键先退回普通模式，不离开终端。
    return PopScope(
      canPop: input.mode == TerminalMode.normal,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) input.exitToNormalMode();
      },
      child: shell,
    );
  }
}
