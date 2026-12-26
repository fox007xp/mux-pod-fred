// P4：root State 的组合适配器（ui/root 区域）— 只负责协作对象的创建和
// dispose 阶段的统筹。
//
// 从 `_TerminalScreenState`（terminal_screen.dart 的 shim + root State）
// 拆出「创建各区域的协作对象、组装 SessionEnv 并注入」这一职责，
// 把 root State 限定为「键、生命周期、dispose 统筹、测试钩子转发、
// build 组合」（arbitration §2、500 行约束）。
//
// 端口实现由 [TerminalScreenPorts]（terminal_screen_ports.dart）承担，
// 本类实现其检查对象（[TerminalPortSource]）。依赖方向：
// root → adapter → ports ← session/herdr/view-input。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import 'widgets/ansi_terminal_model.dart' show TerminalMode;
import '../../services/tmux/tmux_facade.dart';
import 'download_snackbar_display.dart' show downloadSnackBarDisplay;
import 'herdr/herdr_controller.dart';
import 'herdr/herdr_env.dart';
import 'herdr/herdr_types.dart';
import 'herdr_label_input_dialog.dart' show HerdrLabelInputDialog;
import 'input/terminal_input_coordinator.dart';
import 'input/terminal_viewport_port.dart';
import 'input_dialog_content.dart' show InputDialogContent;
import 'session/session_confirm_dialogs.dart';
import 'session/session_connection.dart';
import 'session/session_env.dart';
import 'session/session_lifecycle.dart';
import 'session/session_mutations.dart';
import 'session/session_mutations_teardown.dart';
import 'session/session_poll.dart';
import 'session/session_readers.dart';
import 'session/session_resize.dart';
import 'session/session_runtime.dart';
import 'session/session_tree.dart';
import 'session/terminal_transfer_flow.dart';
import 'terminal_screen_access.dart' show TerminalScreenAccess;
import 'terminal_screen_ports.dart'
    show TerminalPortSource, TerminalScreenPorts;

// 为兼容而再导出（引用方经由 terminal_root_bindings.dart 也能解析）。
export 'terminal_screen_access.dart' show TerminalScreenAccess;

/// root 持有的唯一组合适配器。
///
/// 创建协作对象（initialize），并统筹 P0-P9 的销毁。所有
/// port 实现都委托给 [TerminalScreenPorts]，本类只持有端口读取的根
/// （[TerminalPortSource]）和生命周期。
class TerminalScreenAdapter implements TerminalPortSource {
  TerminalScreenAdapter(this.access);

  @override
  final TerminalScreenAccess access;

  // ---- 协作对象（在 initialize() 中创建、由 ports 引用）----
  late final TerminalScreenPorts ports;
  @override
  late final SessionEnv env;
  @override
  late final SessionRuntimeController runtime;
  @override
  late final HerdrController herdr;
  @override
  late final TerminalInputCoordinator input;
  @override
  late final TerminalViewportPort viewport;
  late final SessionConnectionFlow connection;
  late final SessionLifecycle lifecycle;
  late final TerminalTransferFlow transfer;
  late final SessionResizeFlow resize;
  @override
  late final TmuxSessionMutations mutations;
  late final TmuxSessionTeardown teardown;

  final TmuxFacade _tmux = TmuxFacade();

  // C9：pending 的显示目标（值由 herdr API 生成，root 保管）。
  Object? _pendingTargetIdentity;
  dynamic _pendingCaret;

  /// 普通显示的超链接 pending（herdr OSC 8 超链接实验功能）。
  /// 与 [_pendingCaret] 同型（参见 PendingViewStore）。
  PaneHyperlinks? _pendingHyperlinks;

  @override
  TmuxFacade get tmux => _tmux;

  // ===================== TerminalPortSource（端口的读取根） =====================

  @override
  Object? get pendingTargetIdentity => _pendingTargetIdentity;
  @override
  set pendingTargetIdentity(Object? value) => _pendingTargetIdentity = value;
  @override
  dynamic get pendingCaret => _pendingCaret;
  @override
  PaneHyperlinks? get pendingHyperlinks => _pendingHyperlinks;
  @override
  set pendingHyperlinks(PaneHyperlinks? value) => _pendingHyperlinks = value;
  @override
  set pendingCaret(dynamic value) => _pendingCaret = value;

  // ===================== 生成 =====================

  /// 创建 env / controller，并注入 session 的 collaboration。
  /// 只在 root State 的 initState 里调用一次。
  void initialize() {
    ports = TerminalScreenPorts(this);

    env = SessionEnv(
      ref: access.ref,
      host: ports,
      pendingStore: ports,
      transferHost: ports,
      herdr: ports,
      input: ports,
      viewport: ports,
      tmux: _tmux,
      // 注意：SessionEnv 的字段类型要求非 null 的 DownloadDisplaySpec
      // ，因此纯函数返回 null（不触发）时要返回空的 sentinel。
      // 真正的「不显示」不能依赖 session 侧的 nil 判断（需要改 session）。
      // NG-1：纯函数返回 null（不显示）时就按 null 原样传递。
      downloadSnackBarDisplay: (l10n, next, prevPhase) {
        final spec = downloadSnackBarDisplay(
          l10n as dynamic,
          next as dynamic,
          prevPhase as dynamic,
        );
        if (spec == null) return null;
        return DownloadDisplaySpec(
          message: spec.message,
          backgroundColor: spec.backgroundColor,
        );
      },
    );

    runtime = SessionRuntimeController(env);
    final dialogs = SessionConfirmDialogs(env, runtime);
    connection = SessionConnectionFlow(env, runtime, dialogs: dialogs);
    lifecycle = SessionLifecycle(env, runtime);
    transfer = TerminalTransferFlow(env, runtime);
    resize = SessionResizeFlow(env, runtime);
    mutations = TmuxSessionMutations(env, runtime);
    teardown = TmuxSessionTeardown(
      env,
      runtime,
      connection: connection,
      dialogs: dialogs,
      mutations: mutations,
    );
    final poll = SessionPollEngine(env, runtime, connection: connection);
    final readers = SessionReaderComposer(env, runtime);
    final tree = SessionTreeRefresher(env, runtime);

    // 注入 session collaboration（root 组合的主体）。
    runtime.pollTick = poll.pollPaneContent;
    runtime.recreatePaneReader = readers.recreatePaneReader;
    runtime.refreshSessionTree = tree.refreshSessionTree;
    runtime.startTreeRefresh = tree.startTreeRefresh;
    runtime.scheduleInitialAutoResize = resize.scheduleInitialAutoResize;
    runtime.restoreResizedWindows = resize.restoreResizedWindows;
    runtime.executeAutoResize = resize.executeAutoResize;

    herdr = HerdrController(
      HerdrEnv(
        ref: access.ref,
        contextProvider: () => access.context,
        isMounted: () => access.isMounted,
        isDisposed: () => access.isDisposed,
        backendKind: () => runtime.backendKind,
        can: (required) => runtime.can(required),
        paneWriter: () => runtime.paneWriter,
        sessionId: () => access.sessionId,
        workspaceLabel: () => access.sessionName,
        initialPaneId: () => access.initialPaneId,
        lastPaneId: () => access.lastPaneId,
        clock: access.herdrCacheClock,
        injectedCaretReader: () => access.herdrCaretReader,
        injectedHyperlinkReader: () => access.herdrHyperlinkReader,
        hasInjectedPaneContentReader: () =>
            access.injectedPaneContentReader != null,
        clearTmuxProvider: () => access.ref.read(tmuxProvider.notifier).clear(),
        suspendPolling: () => runtime.suspendPolling(),
        recreateReaders: () => runtime.recreatePaneReader?.call(),
        resetTerminalMode: () => input.resetTerminalMode(),
        resetView: _resetView,
        boostPolling: () => runtime.boostPolling(),
        startPolling: () => runtime.startPolling(),
        resumePolling: () => runtime.resumePolling(),
        attemptReconnect: () => connection.attemptReconnect(),
        cancelPollTimer: () => runtime.cancelPollTimers(),
        setFrameReader: (r) => runtime.frameReader = r,
        clearViewCaret: _clearViewCaret,
        onSplitPaneRequested: (paneId, direction) =>
            mutations.splitPane(paneId, direction),
        sheetHost: ports,
        showLabelInputDialog: _showLabelInputDialog,
        isResizing: () => runtime.isResizing,
        setResizing: (v) => runtime.isResizing = v,
        setTargetSource: (s) => runtime.targetSource = s,
        bodyLinesFor: () => viewport.bodyLineTexts() ?? const [],
        isActive: () => !runtime.isInBackground,
        isSelectModeActive: () =>
            input.modeController.mode == TerminalMode.select,
        notifyScrollbackLinksUpdated: () => access.markNeedsBuild(),
        injectedScrollbackLinkHelperRunner: () =>
            access.herdrScrollbackLinkHelperRunner,
        currentSnapshotIdentity: () =>
            input.scrollFollow.currentSnapshotIdentity,
      ),
    );

    viewport = TerminalViewportPort(access.ansiTextViewKey);
    input = TerminalInputCoordinator(
      ref: access.ref,
      send: ports,
      caps: ports,
      scrollback: ports,
      nav: ports,
      validator: ports,
      host: ports,
      viewport: viewport,
      onApplyBuffered: () => runtime.applyBufferedUpdate(),
      getCanCopyMode: () => runtime.canCopyMode,
      dialogBuilder:
          ({
            required String initialValue,
            required void Function(String value) onValueChanged,
            required Future<void> Function(String value) onSend,
          }) => InputDialogContent(
            initialValue: initialValue,
            onValueChanged: onValueChanged,
            onSend: onSend,
          ),
    );

    // root 接线的生命周期钩子。
    env.onInitialConnect = connection.connectAndSetup;
    env.afterListenersSetup = transfer.ensureListeners;
    env.onReconnectSuccess = connection.onReconnectSuccess;
    env.onResumePolling = resize.onResumed;
    env.onPausePolling = () => herdr.scrollbackLinkReader?.cancelPending();
    env.onDisconnect = () => herdr.scrollbackLinkReader?.cancelPending();

    // herdr 滚动模式的链接读取：把 viewport 确定和 mode 变化
    // 转发给 HerdrScrollbackLinkReader。reader 未赋值时也
    // 不丢弃，所以走 HerdrCaretComposer.notifyViewportSettled。
    input.scrollFollow.onViewportSettled = (identity, lineCount, range) {
      herdr.caret.notifyViewportSettled(identity, lineCount, range);
    };
    input.modeController.onModeChanged = (previous, next) {
      if (previous == TerminalMode.select && next != TerminalMode.select) {
        herdr.scrollbackLinkReader?.endSession();
      }
    };
  }

  void _clearViewCaret() {
    final view = runtime.viewNotifier.value;
    if (view.caret != null) {
      runtime.viewNotifier.value = view.copyWith(caret: null);
    }
  }

  /// herdr 切换、建立会话时清空 view（相当于 HEAD 的 `_switchHerdrTarget` /
  /// `_setupHerdrSession` 的 ①②，NG-1）。
  ///
  /// [hyperlinks] 也和 [caret] 走同一条路径清空。pending 侧
  /// （[_pendingCaret]）不在这里处理（现有 caret 也一样。pending
  /// 会被下一次 poll 的 [SessionViewPipeline.scheduleUpdate] 覆盖）。
  void _resetView() {
    runtime.viewNotifier.value = runtime.viewNotifier.value.copyWith(
      content: '',
      caret: null,
      hyperlinks: null,
    );
    runtime.hasInitialScrolled = false;
  }

  Future<String?> _showLabelInputDialog(HerdrLabelDialogArgs args) async {
    return showDialog<String>(
      context: access.context,
      builder: (_) => HerdrLabelInputDialog(
        title: args.title,
        labelText: args.labelText,
        hintText: args.hintText,
        initialValue: args.initialValue ?? '',
        confirmLabel: args.confirmLabel,
        allowEmpty: args.allowEmpty,
      ),
    );
  }

  // ===================== dispose 阶段统筹（仲裁 §4，由 root 调用） =====================

  /// P1：herdr bridge reset（最前面、单独一个阶段）。
  void disposeP1Bridge() => herdr.disposeBridge();

  /// P3：转发类的 2 个 ProviderSubscription。
  void disposeP3Subscriptions() => transfer.disposeSubscriptions();

  /// P4：poll / tree 定时器。
  void disposeP4Pollers() => runtime.cancelPollTimers();

  /// P5：scrollSend / keyOverlay 定时器（view-input）。
  void disposeP5InputTimers() => input.disposeTimers();

  /// P6：autoResize / background 定时器。
  void disposeP6ResizeTimers() => resize.cancelResizeTimers();

  /// P7：把 herdr cache / identity / resolved target 置为 null。
  void disposeP7Caches() {
    herdr.disposeCaches();
    _pendingTargetIdentity = null;
    _pendingCaret = null;
    _pendingHyperlinks = null;
  }

  /// P8: notifier 群（view → herdrDisplay → herdrPaneIndicator → latency）。
  void disposeP8Notifiers() {
    runtime.disposeViewNotifier();
    herdr.disposeNotifiers();
    runtime.disposeLatencyNotifier();
  }

  /// P9：解除 ScrollController 的 listener。
  void disposeP9Detach() => input.detachScroll();
}
