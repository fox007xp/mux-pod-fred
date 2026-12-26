import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/custom_keys_provider.dart' show customKeysProvider;
import '../../../screens/custom_keys/custom_keys_screen.dart'
    show CustomKeysScreen;
import '../../../services/backend/domain/pane_frame_reader.dart'
    show PaneCaret, PaneHyperlinks;
import '../../../services/backend/domain/wheel_encoder.dart'
    show ScrollSendKind;
import '../../../services/custom_keys/custom_key_button.dart'
    show CustomKeyButton, CustomKeyStep;
import '../../../services/tmux/pane_navigator.dart' show SwipeDirection;
import '../../../widgets/key_overlay_widget.dart' show KeyOverlayState;
import '../../../widgets/dialogs/custom_key_button_editor_dialog.dart'
    show CustomKeyButtonEditorDialog;
import '../widgets/ansi_terminal_model.dart' show KeyInputEvent, TerminalMode;
import 'terminal_input_mode.dart' show ScrollModeSource, TerminalBufferedUpdate;
import 'terminal_input_ports.dart'
    show
        TerminalInputCapabilities,
        TerminalInputHost,
        TerminalNavigationPort,
        TerminalPaneSendPort,
        TerminalScrollbackPort,
        TerminalTargetIdentityValidator;
import 'terminal_key_sender.dart' show MultilineSendResult, TerminalKeySender;
import 'terminal_mode_controller.dart' show TerminalModeController;
import 'terminal_navigation_controller.dart' show TerminalNavigationController;
import 'terminal_scroll_follow_controller.dart'
    show TerminalScrollFollowController;
import 'terminal_scroll_send_controller.dart' show TerminalScrollSendController;
import 'terminal_viewport_port.dart' show TerminalViewportPort;

/// 构建输入对话框内容 Widget 的构建函数（由 ui 层提供）。
typedef TerminalInputDialogBuilder =
    Widget Function({
      required String initialValue,
      required void Function(String value) onValueChanged,
      required Future<void> Function(String value) onSend,
    });

/// view-input 层的门面，root State 只持有唯一实例（`_input`）。
///
/// 协调 AnsiTextView / SpecialKeysBar 的回调接线与模式切换，对外部模块
/// （session-runtime / ui）提供 mode 与各类 API，并持有 `_savedCommandInput`
/// （C8）。所有协作对象均为 `late final`（在 root 初始化时
/// 创建），不持有 context，需要时通过方法参数传入。
class TerminalInputCoordinator {
  TerminalInputCoordinator({
    required this.ref,
    required this.send,
    required this.caps,
    required this.scrollback,
    required this.nav,
    required this.validator,
    required this.host,
    required this.viewport,
    required void Function() onApplyBuffered,
    required bool Function() getCanCopyMode,
    this.dialogBuilder,
  }) : _onApplyBuffered = onApplyBuffered,
       _getCanCopyMode = getCanCopyMode {
    _mode = TerminalModeController(
      ref: ref,
      scrollback: scrollback,
      validator: validator,
    );
    _scrollSend = TerminalScrollSendController(
      ref: ref,
      send: send,
      caps: caps,
      host: host,
      copyModeDetected: () => _mode.isCopyModeDetected,
    );
    _keySender = TerminalKeySender(
      ref: ref,
      send: send,
      caps: caps,
      host: host,
      copyModeDetected: () => _mode.isCopyModeDetected,
    );
    _follow = TerminalScrollFollowController(
      scrollback: scrollback,
      viewport: viewport,
      nav: nav,
      host: host,
      validator: validator,
      mode: () => _mode.mode,
    );
    _navigation = TerminalNavigationController(ref: ref, caps: caps, nav: nav);

    // 顶部过度滚动 → 切换到 select 模式（TERM-SCROLL-002/003 约定）。
    _follow.onEnterSelectForHistory = () {
      _mode.applySelectForHistory();
      host.markNeedsBuild();
    };
  }

  final WidgetRef ref;
  final TerminalPaneSendPort send;
  final TerminalInputCapabilities caps;
  final TerminalScrollbackPort scrollback;
  final TerminalNavigationPort nav;
  final TerminalTargetIdentityValidator validator;
  final TerminalInputHost host;
  final TerminalViewportPort viewport;
  final void Function() _onApplyBuffered;
  final bool Function() _getCanCopyMode;
  final TerminalInputDialogBuilder? dialogBuilder;

  late final TerminalModeController _mode;
  late final TerminalScrollSendController _scrollSend;
  late final TerminalKeySender _keySender;
  late final TerminalScrollFollowController _follow;
  late final TerminalNavigationController _navigation;

  // 保留 EnterCommand 输入内容（关闭底部弹窗也保留，C8）。
  String _savedCommandInput = '';

  // --- 公开 getters（root build / ui / session） ---

  TerminalMode get mode => _mode.mode;
  ScrollModeSource get scrollModeSource => _mode.source;
  bool get isCopyModeDetected => _mode.isCopyModeDetected;
  double get zoomScale => _mode.zoomScale;
  double get effectiveZoom => _mode.effectiveZoom;
  bool get isZoomed => _mode.isZoomed;
  bool get isBottomLock => _follow.isBottomLock;
  bool get isUserScrollDragging => _follow.isUserScrollDragging;
  bool get shouldFollowBottom => _follow.shouldFollowBottom;

  /// 发送队列中积压的输入条数（用于 root 的 `queuedCount` 展示，与 HEAD 的
  /// `_inputQueue.length` 相同）。
  int get queuedCount => _keySender.queuedLength;

  /// C7 选择缓冲区内容（供 root 的测试钩子转发读取）。
  bool get hasBufferedUpdate => _mode.hasBufferedUpdate;
  String get bufferedContent => _mode.bufferedContent;

  /// 设置捏合缩放的预览倍率（相当于 AnsiTextView.onZoomChanged）。
  void setZoomScale(double scale) => _mode.onZoomChanged(scale);

  /// 浮动按钮点击（对应 HEAD 的 `_scrollToBottomFollowing`，锁定时先解锁再跟随）。
  void scrollToBottomFollowing() {
    if (_follow.isBottomLock) _follow.toggleBottomLock(false);
    _follow.scrollToBottomFollowing();
  }

  /// 浮动按钮长按（对应 HEAD L3519-3521，开启锁定并跟随底部）。
  void lockBottom() {
    _follow.toggleBottomLock(true);
    _follow.scrollToBottomFollowing();
  }

  /// 清空发送队列（对应 root 的 `ClearQueue` 入口，HEAD 的 `_inputQueue.clear`）。
  void clearInputQueue() => _keySender.clearQueue();

  /// 按键浮层显示状态（由 root 传给界面外壳，与输入侧共享）。
  KeyOverlayState get keyOverlayState => _keySender.keyOverlayState;

  TerminalScrollFollowController get scrollFollow => _follow;

  /// 模式变化通知的注册入口（root 在此设置 `onModeChanged`）。
  TerminalModeController get modeController => _mode;

  // --- 模式切换（副作用顺序严格遵循 HEAD L1036-1143，R1/R2） ---

  /// 恢复普通模式（TERM-MODE-RESET-001）。
  void resetTerminalMode() {
    _scrollSend.discard();
    _mode.restoreScrollSendZoom();
    _mode.applyNormal();
    _follow.resetFollowFlags();
    host.markNeedsBuild();
  }

  /// 进入 scrollSend 模式（TERM-MODE-UI-001）。
  void enterScrollSendMode() {
    _scrollSend.discard();
    _mode.applyScrollSendFitZoom();
    _mode.applyScrollSend();
    _follow.resetFollowFlags();
    host.markNeedsBuild();
    viewport.scrollToBottom();
    // 模式切换会重建 AnsiTextView 并更换 ScrollPosition，
    // 重建后需重新获取 currentState 并再次发起滚到底部。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      viewport.scrollToBottom();
    });
  }

  /// 进入 select 模式（TERM-MODE-UI-002）。
  void enterSelectMode() {
    _scrollSend.discard();
    _mode.restoreScrollSendZoom();
    _mode.applySelectManual();
    _follow.resetFollowFlags();
    host.markNeedsBuild();
    if (_getCanCopyMode()) {
      // inventory: TERM-COPY-001
      // ignore: unawaited_futures
      _keySender.enterTmuxCopyMode();
    }
    _follow.loadHistoryForScroll();
  }

  /// 回到 normal 模式（TERM-MODE-UI-003）。
  void exitToNormalMode() {
    _scrollSend.discard();
    _mode.restoreScrollSendZoom();
    if (_mode.mode == TerminalMode.select) {
      if (_getCanCopyMode()) {
        // ignore: unawaited_futures
        _keySender.cancelTmuxCopyMode();
      }
      _onApplyBuffered();
    }
    _mode.applyNormal();
    host.markNeedsBuild();
  }

  // --- 由 session poll 触发的自动模式切换（H4、D2） ---

  /// 自动检测 tmux copy-mode（poll → select(tmux)），fromScrollSend 表示
  /// 由 scrollSend → select 的切换路径。
  void handleTmuxCopyModeDetected({required bool fromScrollSend}) {
    _mode.applySelectTmux(fromScrollSend: fromScrollSend);
    _follow.resetFollowFlags();
    if (fromScrollSend) {
      _scrollSend.discard();
      _mode.restoreScrollSendZoom();
      send.recordHerdrSwitchEvent('copy-mode auto transition from scrollSend');
    }
    host.markNeedsBuild();
  }

  /// tmux copy-mode 结束（poll → 回到 normal 并应用选择缓冲）。
  void handleTmuxCopyModeEnded() {
    _mode.applyTmuxEnded();
    host.markNeedsBuild();
    _onApplyBuffered();
  }

  /// 将最近观测到的 paneMode 转发给 scrollSend 控制器（H4②）。
  void observePaneMode(String paneMode) {
    _scrollSend.observePaneMode(paneMode);
  }

  // --- C7 选择缓冲区（供 session 使用） ---

  void captureSelectUpdate({
    required String content,
    PaneCaret? caret,
    PaneHyperlinks? hyperlinks,
    Object? targetIdentity,
  }) {
    _mode.captureSelectUpdate(
      content: content,
      caret: caret,
      hyperlinks: hyperlinks,
      targetIdentity: targetIdentity,
    );
  }

  TerminalBufferedUpdate? takeBufferedUpdate() => _mode.takeBufferedUpdate();

  // --- C1 / C2（供 session 使用） ---

  /// 滚动到光标位置（带守卫，100ms 延迟并检查 mounted/_isDisposed），由 session
  /// poll 的首次显示与光标跟随调用。
  void scrollToCaret() => _follow.scrollToCaret();

  /// 发送队列中的输入（由 session 的 `_onReconnectSuccess` 调用，C2）。
  Future<void> flushInputQueue() => _keySender.flushInputQueue();

  // --- AnsiTextView / SpecialKeysBar 接线（root build 用） ---

  /// onKeyInput 回调（scrollSend 中使用专用处理器，其余模式在允许输入时
  /// 用常规处理器，不允许时返回 null，与 HEAD L3430-3436 一致）。
  void Function(KeyInputEvent)? keyInputCallbackFor() {
    if (_mode.mode == TerminalMode.scrollSend) {
      return _keySender.handleScrollSendKeyInput;
    }
    return caps.canSendText ? _keySender.handleKeyInput : null;
  }

  /// onScrollSendTicks 接线（仅在 scrollSend 模式且未检测到 copy-mode 时累积）。
  void onScrollSendTicks(int ticks) {
    if (_mode.mode != TerminalMode.scrollSend) return;
    if (_mode.isCopyModeDetected) return;
    _scrollSend.onTicks(ticks);
  }

  /// onArrowSwipe 接线（其它能力开关由 root build 侧的 caps 控制）。
  void Function(String)? get onArrowSwipe =>
      caps.canSendSpecialKey ? _keySender.sendSpecialKeyWithOverlay : null;

  /// onTwoFingerSwipe 接线。
  void Function(SwipeDirection)? get onTwoFingerSwipe =>
      caps.canFocusDirection ? _navigation.handleTwoFingerSwipe : null;

  /// navigableDirections 接线。
  Map<SwipeDirection, bool>? get navigableDirections =>
      caps.canFocusDirection ? _navigation.navigableDirections() : null;

  /// SpecialKeysBar.onKeyPressed 接线。
  void sendKeyWithOverlay(String key) => _keySender.sendKeyWithOverlay(key);

  /// SpecialKeysBar.onSpecialKeyPressed 接线。
  void sendSpecialKeyWithOverlay(String tmuxKey) =>
      _keySender.sendSpecialKeyWithOverlay(tmuxKey);

  /// onTap（FAB 表示）接线。
  void showScrollToBottomButton() => host.showScrollToBottomButton();

  /// 重置缩放（供 ui 菜单调用，委托给底层 AnsiTextView）。
  void resetZoom() => viewport.resetZoom();

  // --- 输入对话框（C8） ---

  /// 打开命令输入底部弹窗（不持有 context，通过参数传入）。
  Future<void> showInputDialog(BuildContext context) async {
    final builder = dialogBuilder;
    if (builder == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => builder(
        initialValue: _savedCommandInput,
        onValueChanged: (value) {
          // 实时保存输入内容。
          _savedCommandInput = value;
        },
        onSend: (value) async {
          // inventory: TERM-INPUT-008
          final result = await _keySender.sendMultilineText(value);
          // 发送成功后清空输入内容。
          if (result == MultilineSendResult.sent) _savedCommandInput = '';
          if (sheetContext.mounted) Navigator.pop(sheetContext);
          // 没发出去时草稿保留。输入面板是 modal 路由，会盖住页面级 SnackBar，
          // 所以先关闭面板再显示失败提示。
          if (result == MultilineSendResult.needsConnection) {
            host.notifyMultilineNeedsConnection();
          } else if (result == MultilineSendResult.failed) {
            host.notifyInputSendFailed();
          }
        },
      ),
    );
    host.showScrollToBottomButton();
  }

  // --- 自定义按键入口 ---

  Future<void> editCustomButton(
    CustomKeyButton button,
    BuildContext context,
  ) async {
    final result = await showDialog<(String, List<CustomKeyStep>)>(
      context: context,
      builder: (_) => CustomKeyButtonEditorDialog(
        initialLabel: button.label,
        initialSteps: button.steps,
        onDelete: () =>
            ref.read(customKeysProvider.notifier).deleteButton(button.id),
      ),
    );
    if (result != null && context.mounted) {
      ref
          .read(customKeysProvider.notifier)
          .updateButton(button.id, label: result.$1, steps: result.$2);
    }
  }

  void openCustomKeysScreen(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CustomKeysScreen()));
  }

  // --- 测试钩子（root State 用同名方法转发） ---

  @visibleForTesting
  ScrollModeSource scrollModeSourceForTesting() => _mode.source;

  @visibleForTesting
  bool hasBufferedUpdateForTesting() => _mode.hasBufferedUpdate;

  @visibleForTesting
  String bufferedContentForTesting() => _mode.bufferedContent;

  @visibleForTesting
  PaneHyperlinks? bufferedHyperlinksForTesting() => _mode.bufferedHyperlinks;

  @visibleForTesting
  void overrideScrollSendKindForTesting(ScrollSendKind? kind) {
    _scrollSend.setKindOverrideForTesting(kind);
  }

  @visibleForTesting
  Future<void> loadHistoryForScrollForTesting({bool preservePosition = false}) {
    return _follow.loadHistoryForScroll(preservePosition: preservePosition);
  }

  @visibleForTesting
  void sendSpecialKeyForTesting(String tmuxKey) {
    _keySender.sendSpecialKeyForTesting(tmuxKey);
  }

  /// P5：销毁 scrollSend 定时器与按键浮层（root dispose 时调用）。
  void disposeTimers() {
    _scrollSend.dispose();
    _keySender.dispose();
  }

  /// P9：移除跟随滚动的 ScrollController 监听器（root dispose 时调用）。
  void detachScroll() {
    _follow.detach();
  }
}
