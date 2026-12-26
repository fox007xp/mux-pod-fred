// session-runtime 领域的组合根（root State 持有的单一状态所有者）。
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../services/backend/domain/pane_content_reader.dart';
import '../../../../services/backend/domain/pane_frame_reader.dart';
import '../../../../services/backend/domain/pane_writer.dart';
import '../../../../services/backend/domain/multiplexer_backend.dart'
    show MultiplexerBackendKind;
import '../../../../services/terminal/adaptive_polling.dart';
import '../target_source.dart';
import 'session_env.dart';
import 'session_models.dart';
import 'session_view_pipeline.dart';

/// session-runtime 的单一状态所有者与组合根。
///
/// - 持有展示数据 [`viewNotifier`] 与 [`latencyNotifier`]（P8 阶段销毁）
/// - 持有轮询定时器与自适应间隔状态（P4 阶段销毁）
/// - 持有 reader/writer/targetSource 指针与能力 getter
/// - 帧节流与界面更新委托给 [`SessionViewPipeline`]（拆出的插槽）
class SessionRuntimeController {
  SessionRuntimeController(this.env) {
    _pipeline = SessionViewPipeline(
      env,
      MutableViewState(viewNotifier),
      input: env.input,
      // NG-3：由切换位置（session_mutations）负责置为 false 的唯一持有字段。
      hasInitialScrolled: () => hasInitialScrolled,
      setHasInitialScrolled: (v) => hasInitialScrolled = v,
    );
  }

  final SessionEnv env;

  // ---- 展示数据（P8：按 viewNotifier → latencyNotifier 顺序销毁 · 仲裁规则 §4.5）----
  final ValueNotifier<TerminalViewData> viewNotifier =
      ValueNotifier<TerminalViewData>(const TerminalViewData());
  final ValueNotifier<int> latencyNotifier = ValueNotifier<int>(0);

  // ---- 轮询控制（P4 阶段销毁）----
  Timer? pollTimer;
  Timer? treeRefreshTimer;
  int _pollGeneration = 0;
  bool get canPoll => !isDisposed && !pollingSuspended && !isInBackground;
  bool isPolling = false;
  bool isDisposed = false;

  // ---- 自适应轮询（实测项 · TERM-LIFE-015/017）----
  int currentPollingInterval = 100;
  static const int minPollingInterval = 50;
  static const int maxPollingInterval = 2000;
  int unchangedPolls = 0;
  String? lastPolledContent;

  // ---- 连接状态（对 UI 只读）----
  dynamic sshState;
  String? connectionError;
  bool isConnecting = false;

  // ---- 能力与后端类型----
  PaneWriter? paneWriter;
  PaneContentReader? paneReader;
  PaneFrameReader? frameReader;
  TargetSource? targetSource;
  MultiplexerBackendKind backendKind = MultiplexerBackendKind.unknown;
  Object? tmuxVersion; // TmuxVersionInfo?

  // ---- 守卫 ----
  bool isCreatingWindow = false;
  bool isResizing = false;
  bool pollingSuspended = false;
  bool isInBackground = false;
  bool directInputEnabled = true;

  // ---- 表示追従 ----
  bool hasInitialScrolled = false;
  bool isBottomLock = false;
  bool isUserScrollDragging = false;
  bool isProgrammaticScroll = false;
  bool isPinnedToBottom = true;

  // ---- 帧节流（实体由 pipeline 持有）----
  late final SessionViewPipeline _pipeline;
  SessionViewPipeline get pipeline => _pipeline;

  // ---------------------------------------------------------------------------
  // 能力 getter（设计 §1.1 I · 原位置 L698-751）
  // ---------------------------------------------------------------------------

  /// 指定的操作能力在当前后端下是否可用。
  bool can(PaneCapabilities required) {
    final caps = _paneCapabilities;
    return (required.sendText == false || caps.sendText) &&
        (required.sendKeys == false || caps.sendKeys) &&
        (required.focus == false || caps.focus) &&
        (required.split == false || caps.split) &&
        (required.close == false || caps.close) &&
        (required.rename == false || caps.rename) &&
        (required.zoom == false || caps.zoom) &&
        (required.resize == false || caps.resize) &&
        (required.paste == false || caps.paste) &&
        (required.copyMode == false || caps.copyMode) &&
        (required.imageTransfer == false || caps.imageTransfer) &&
        (required.workspaceCrud == false || caps.workspaceCrud) &&
        (required.tabCrud == false || caps.tabCrud) &&
        (required.absoluteResize == false || caps.absoluteResize) &&
        (required.wheelSend == false || caps.wheelSend);
  }

  PaneCapabilities get _paneCapabilities =>
      paneWriter?.capabilities ?? const PaneCapabilities();

  /// 当前后端的执行能力集合（供 root 的测试钩子转发使用）。
  PaneCapabilities get paneCapabilities => _paneCapabilities;

  bool get canSendText => can(const PaneCapabilities(sendText: true));
  bool get canSendSpecialKey => can(const PaneCapabilities(sendKeys: true));
  bool get canFocusDirection => can(const PaneCapabilities(focus: true));
  bool get canSplitPane => can(const PaneCapabilities(split: true));
  bool get canCopyMode => can(const PaneCapabilities(copyMode: true));
  bool get canPaste => can(const PaneCapabilities(paste: true));
  bool get canWheelSend => can(const PaneCapabilities(wheelSend: true));

  // ---------------------------------------------------------------------------
  // 轮询控制（原位置 L1958-2063 · P4 销毁对象）
  // ---------------------------------------------------------------------------

  /// 启动首次轮询（`_startPolling`）。
  void startPolling() {
    _pollGeneration++;
    pollTimer?.cancel();
    scheduleNextPoll();
  }

  /// 调度下一次轮询（`_scheduleNextPoll`）。
  void scheduleNextPoll() {
    if (!canPoll) return;
    pollTimer?.cancel();
    final generation = _pollGeneration;
    pollTimer = Timer(Duration(milliseconds: currentPollingInterval), () async {
      if (!canPoll || generation != _pollGeneration) return;
      await onPollTick();
      if (generation == _pollGeneration) scheduleNextPoll();
    });
  }

  /// 每个轮询周期执行一次，实现由 SessionPollEngine 注入。
  Future<void> Function()? pollTick;
  Future<void> onPollTick() async {
    if (!canPoll) return;
    final fn = pollTick;
    if (fn != null) {
      await fn();
    }
  }

  // ---- 协作者注入（由 root State 负责接线）----

  /// 重新创建 reader/writer（由 session_readers 注入）。
  void Function()? recreatePaneReader;

  /// 刷新会话树（由 session_tree 注入）。
  Future<void> Function()? refreshSessionTree;
  void Function()? startTreeRefresh;

  /// 自动调整尺寸（由 session_resize 注入）。
  void Function()? scheduleInitialAutoResize;
  Future<void> Function()? restoreResizedWindows;

  /// _executeAutoResize（由 session_resize 注入，参数为 pane）。
  Future<void> Function(Object pane, {bool force})? executeAutoResize;

  /// 按键输入后的立即加速轮询（`_boostPolling`）。
  void boostPolling() {
    if (currentPollingInterval == minPollingInterval) return;
    currentPollingInterval = minPollingInterval;
    pollTimer?.cancel();
    scheduleNextPoll();
  }

  /// 適応型間隔更新（`_updatePollingInterval`）。
  void updatePollingInterval({bool copyModeActive = false}) {
    final recommended = AdaptivePollingInterval.calculateInterval(
      unchangedPolls,
    );
    final maxInterval = copyModeActive
        ? 500
        : SessionRuntimeController.maxPollingInterval;
    currentPollingInterval = recommended.clamp(minPollingInterval, maxInterval);
  }

  /// 停止轮询（P4）。
  void cancelPollTimers() {
    _pollGeneration++;
    pollTimer?.cancel();
    pollTimer = null;
    treeRefreshTimer?.cancel();
    treeRefreshTimer = null;
  }

  /// 挂起 / 恢复（herdr 通过 suspendPolling/resumePolling 回调间接控制）。
  void suspendPolling() {
    pollingSuspended = true;
    cancelPollTimers();
  }

  void resumePolling() {
    pollingSuspended = false;
  }

  // ---------------------------------------------------------------------------
  // 应用界面更新（委托给 pipeline，经 C1/C9 通道）
  // ---------------------------------------------------------------------------

  void scheduleUpdate(
    String content, {
    Object? targetIdentity,
    dynamic caret,
    PaneHyperlinks? hyperlinks,
  }) {
    _pipeline.scheduleUpdate(
      content,
      targetIdentity: targetIdentity,
      caret: caret,
      hyperlinks: hyperlinks,
    );
  }

  void applyBufferedUpdate() => _pipeline.applyBufferedUpdate();

  /// P8a：销毁 viewNotifier（由 root State 在 dispose 时调用）。
  void disposeViewNotifier() {
    viewNotifier.dispose();
  }

  /// P8c：销毁 latencyNotifier（在 viewNotifier 之后调用 · 仲裁规则 §4.5）。
  void disposeLatencyNotifier() {
    latencyNotifier.dispose();
  }
}
