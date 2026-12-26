import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/ansi_terminal_model.dart' show TerminalMode;
import 'terminal_input_ports.dart'
    show
        TerminalInputHost,
        TerminalNavigationPort,
        TerminalScrollbackPort,
        TerminalTargetIdentityValidator;
import 'terminal_viewport_port.dart' show TerminalViewportPort;

/// Scroll 跟随与深层历史加载的唯一所有者（TERM-SCROLL-001~004、
/// TERM-LIFE-020、C1）。
///
/// 持有底部钉住的 4 个标志位，以及深层历史加载中标志位。
/// `_scrollToCaret`（C1、100ms 延迟 + mounted/disposed 守卫）也由这里持有。
/// 显示内容的读写经 [TerminalScrollbackPort]，viewport 操作经
/// [TerminalViewportPort]，显示目标核对经
/// [TerminalTargetIdentityValidator]。
class TerminalScrollFollowController {
  TerminalScrollFollowController({
    required this.scrollback,
    required this.viewport,
    required this.nav,
    required this.host,
    required this.validator,
    required TerminalMode Function() mode,
  }) : _mode = mode;

  final TerminalScrollbackPort scrollback;
  final TerminalViewportPort viewport;
  final TerminalNavigationPort nav;
  final TerminalInputHost host;
  final TerminalTargetIdentityValidator validator;
  final TerminalMode Function() _mode;

  /// 顶部过度滚动时切换到 select（由 coordinator 设置。相当于 HEAD 的
  /// `_loadDeepHistoryOnScroll` 里的 setState：mode.applySelectForHistory +
  /// markNeedsBuild。必须在加载深层历史之前同步应用）。
  void Function()? onEnterSelectForHistory;

  /// 通知 herdr OSC 8 超链接滚动模式的链接读取。
  /// 在滚动停止时（[onScrollNotification] 的
  /// ScrollEndNotification 分支）与快照确定时（
  /// [loadHistoryForScroll] 成功后）直接调用（不做 debounce；
  /// reader 侧自带 400ms debounce 与 2 秒 trailing-edge）。
  /// 仅在 select 模式下调用。参数不可为 null。不抛异常。同步。
  void Function(
    ({Object? identity, int generation}) snapshotIdentity,
    int lineCount,
    ({int top, int bottom}) visibleRange,
  )?
  onViewportSettled;

  /// 传给 [onViewportSettled] 的快照代次。
  ///
  /// [loadHistoryForScroll] 在 select 模式下成功确定内容时
  /// 每次自增（即使 pane、epoch 相同，
  /// 也用于区分快照已被替换。底层的
  /// pane/epoch/adapter identity 由 [scrollback.captureTargetIdentity]
  /// 另外负责）。
  int _snapshotGeneration = 0;

  /// 当前快照的 identity。
  ///
  /// 快照一次都没确定过时为 `null`（[_snapshotGeneration]
  /// 为 0）。链接叠加会把它与 `ScrollbackLinkCache` 的代次
  /// 核对，不一致时（切换到新快照后、
  /// 缓存里只有旧代次的结果）就不叠加，
  /// 以免把快照替换后的结果混进显示。
  ({Object? identity, int generation})? get currentSnapshotIdentity {
    if (_snapshotGeneration == 0) return null;
    return (
      identity: scrollback.captureTargetIdentity(),
      generation: _snapshotGeneration,
    );
  }

  /// 与底部的距离小于等于该值即视为「正在显示最底部」（float 误差对策）。
  static const double _bottomFollowEpsilon = 1.0;

  /// 正在显示最底部（钉住）。为 true 期间跟随内容更新。
  bool _isPinnedToBottom = true;

  /// 长按 FAB 触发的底部锁定。
  bool _isBottomLock = false;

  /// 用户是否正在拖动（暂停跟随，拖动结束后解除）。
  bool _isUserScrollDragging = false;

  /// 是否正处于点击 FAB 等程序化滚动中。
  bool _isProgrammaticScroll = false;

  /// 深层历史（全部 scrollback）自动加载中标志位。
  bool _isLoadingDeepHistory = false;

  /// 持有的 ScrollController（接收 root 的 `_terminalScrollController` 并注册 listener）。
  ScrollController? _attachedController;

  /// 是否已 [detach]（detach 后不再调用 [onViewportSettled]。
  /// `onScrollNotification` 由 widget 的 `NotificationListener` 直接
  /// 调用，不属于 `attach`/`detach` 的作用范围，因此用该标志位单独守卫）。
  bool _isDetached = false;

  // ----（被读取）----
  bool get isPinnedToBottom => _isPinnedToBottom;
  bool get isBottomLock => _isBottomLock;
  bool get isUserScrollDragging => _isUserScrollDragging;

  /// 是否应跟随内容更新（钉住或锁定）。
  bool get shouldFollowBottom => _isPinnedToBottom || _isBottomLock;

  // ----（root 执行 attach/detach）----
  void attach(ScrollController controller) {
    _attachedController = controller;
    controller.addListener(onScroll);
    _isDetached = false;
  }

  void detach() {
    _attachedController?.removeListener(onScroll);
    _attachedController = null;
    _isDetached = true;
  }

  // ---- FAB 操作 / 拖动 / 滚动 ----

  /// 锁定的 ON/OFF（ui 的 FAB 长按）。锁定期间 FAB 常驻显示并跟随。
  void toggleBottomLock(bool value) {
    if (_isBottomLock == value) return;
    _isBottomLock = value;
    host.markNeedsBuild();
  }

  /// 模式切换时重置 3 个 follow 标志位（与 HEAD 各处切换的 setState 相同）。
  void resetFollowFlags() {
    _isBottomLock = false;
    _isUserScrollDragging = false;
    _isProgrammaticScroll = false;
  }

  /// 滚动时显示滚动按钮（与 HEAD 的 `_onTerminalScroll` 相同）。
  void onScroll() {
    final controller = _attachedController;
    // 程序化滚动期间，不因中间通知把钉住判定置为 false。
    if (controller != null && controller.hasClients && !_isProgrammaticScroll) {
      _isPinnedToBottom =
          controller.position.extentAfter <= _bottomFollowEpsilon;
    }
    if (_isPinnedToBottom) return;
    host.showScrollToBottomButton();
  }

  /// 滚动通知入口（`NotificationListener<ScrollNotification>`）。
  bool onScrollNotification(ScrollNotification n) {
    // 横向滚动（AnsiTextView 内的 horizontal ScrollView）不在处理范围。
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollStartNotification) {
      handleUserScrollDrag(n.dragDetails != null);
    } else if (n is ScrollUpdateNotification) {
      handleUserScrollDrag(n.dragDetails != null);
    } else if (n is ScrollEndNotification) {
      _isUserScrollDragging = false;
      // 滚动停止通知（不做 debounce，由 reader 侧负责）。
      if (_mode() == TerminalMode.select) {
        _notifyViewportSettled();
      }
    } else if (n is OverscrollNotification) {
      // inventory: TERM-SCROLL-002
      return onTerminalOverscroll(n);
    }
    return false;
  }

  /// 用户拖动开始/更新通知的公共处理。
  void handleUserScrollDrag(bool isUserDrag) {
    if (!isUserDrag) return;
    _isUserScrollDragging = true;
    if (_isBottomLock) {
      _isBottomLock = false;
      host.markNeedsBuild();
    }
  }

  /// 由 FAB 操作触发的滚到底部（点击与长按共用）。
  void scrollToBottomFollowing() {
    _isPinnedToBottom = true;
    _isProgrammaticScroll = true;
    unawaited(
      viewport.scrollToBottom().then((_) {
        _isProgrammaticScroll = false;
        _isPinnedToBottom = true;
      }),
    );
  }

  /// 顶部过度滚动 → 加载深层历史（仅 select、D12）。
  bool onTerminalOverscroll(OverscrollNotification n) {
    if (n.metrics.axis == Axis.vertical &&
        n.overscroll < 0 &&
        _mode() == TerminalMode.normal &&
        !_isLoadingDeepHistory) {
      // inventory: TERM-SCROLL-003
      // ignore: unawaited_futures
      loadDeepHistoryOnScroll();
    }
    return false;
  }

  /// 滚动到顶部时自动加载深层历史（切换到 select、D12）。
  Future<void> loadDeepHistoryOnScroll() async {
    if (_isLoadingDeepHistory) return;
    _isLoadingDeepHistory = true;
    if (_mode() != TerminalMode.select) {
      // 与 HEAD 的 `_loadDeepHistoryOnScroll` 中 setState 相同的赋值集合。
      onEnterSelectForHistory?.call();
      resetFollowFlagsFromHistoryEntry();
    }
    try {
      await loadHistoryForScroll(preservePosition: true);
    } finally {
      _isLoadingDeepHistory = false;
    }
  }

  /// 进入 select（用于加载历史）时重置 3 个 follow 标志位。
  void resetFollowFlagsFromHistoryEntry() {
    _isBottomLock = false;
    _isUserScrollDragging = false;
    _isProgrammaticScroll = false;
  }

  // inventory: TERM-LIFE-020
  /// select 模式开始时获取历史（与 HEAD 的 `_loadHistoryForScroll` 相同）。
  Future<void> loadHistoryForScroll({bool preservePosition = false}) async {
    // A3改：开始读取深层历史前记录显示目标同一性（完成时核对）。
    final identity = scrollback.captureTargetIdentity();
    final content = await scrollback.readScrollbackContent();
    if (!host.isMounted || host.isDisposed) return;
    // A3改：await 完成后核对显示目标，不一致则丢弃。
    if (!validator.isCurrent(identity)) return;
    // 仅 select（4 条路径分离、D12）：await 之后的模式守卫。
    if (_mode() != TerminalMode.select) return;
    if (content == null) return;

    if (preservePosition) {
      // 从滚动顶部自动加载：按前置新增的行数校正位置，
      // 让原本位于最顶部的行留在同一位置（避免跳到中间）。
      final oldContent = scrollback.displayedContent;
      final oldLines = oldContent.isEmpty
          ? 0
          : '\n'.allMatches(oldContent).length + 1;
      final newLines = content.isEmpty
          ? 0
          : '\n'.allMatches(content).length + 1;
      final prepended = newLines - oldLines;
      scrollback.setDisplayedContent(content);
      _snapshotGeneration++;
      if (prepended > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (host.isMounted && !host.isDisposed) {
            viewport.jumpToLineFromTop(prepended);
          }
          _notifyViewportSettledIfActive();
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _notifyViewportSettledIfActive();
        });
      }
    } else {
      scrollback.setDisplayedContent(content);
      _snapshotGeneration++;
      // 对齐到实时位置（末尾），并可由此向上回溯历史。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (host.isMounted && !host.isDisposed) {
          viewport.scrollToBottom();
        }
        _notifyViewportSettledIfActive();
      });
    }
  }

  /// 先过 mounted/disposed 守卫再调用 [_notifyViewportSettled]
  /// （post-frame 回调共用的守卫）。
  void _notifyViewportSettledIfActive() {
    if (!host.isMounted || host.isDisposed) return;
    if (_isDetached) return;
    // 仅 select（与 D12 的 4 条路径分离同一纪律）：此时若模式
    // 已不是 select 就不调用。
    if (_mode() != TerminalMode.select) return;
    _notifyViewportSettled();
  }

  /// 向 [onViewportSettled] 通知当前 viewport 状态。
  ///
  /// [viewport.visibleLineRange] 为 `null`（布局未确定）时，
  /// 在下一帧只重试一次（不再做更多重试）。
  void _notifyViewportSettled([int attempt = 0]) {
    final callback = onViewportSettled;
    if (callback == null) return;
    if (_isDetached) return;
    final range = viewport.visibleLineRange();
    if (range == null) {
      if (attempt >= 1) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!host.isMounted || host.isDisposed) return;
        if (_isDetached) return;
        if (_mode() != TerminalMode.select) return;
        _notifyViewportSettled(attempt + 1);
      });
      // 仅靠这个回调不一定会预约下一帧
      // （没有其他预约来源时触发会延迟）。这里显式
      // 预约一帧。
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    callback(
      (
        identity: scrollback.captureTargetIdentity(),
        generation: _snapshotGeneration,
      ),
      _currentLineCount(),
      range,
    );
  }

  /// [scrollback.displayedContent] 的行数（与 [loadHistoryForScroll] 的
  /// `prepended` 计算方式一致）。
  int _currentLineCount() {
    final content = scrollback.displayedContent;
    return content.isEmpty ? 0 : '\n'.allMatches(content).length + 1;
  }

  // inventory: TERM-SCROLL-004
  /// 滚动到 caret 位置（C1，保持 100ms 延迟 + mounted/_isDisposed 守卫）。
  void scrollToCaret() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (!host.isMounted || host.isDisposed) return;
      // Phase 4：herdr 只有在持有有效 caret snapshot（位置已知，x/y 非 null）时
      // 才使用 scrollToCaret，否则对齐末尾。
      // tmux 有真实光标位置，因此仍按原有方式居中。
      if (nav.isHerdr) {
        final caret = scrollback.displayedCaret;
        if (caret != null && caret.visible && caret.hasPosition) {
          viewport.scrollToCaret();
        } else {
          viewport.scrollToBottom();
        }
      } else {
        viewport.scrollToCaret();
      }
    });
  }

  /// 测试钩子：加载历史（由 root 转发，用于验证 TERM-LIFE-020）。
  Future<void> loadHistoryForScrollForTesting({bool preservePosition = false}) {
    return loadHistoryForScroll(preservePosition: preservePosition);
  }
}
