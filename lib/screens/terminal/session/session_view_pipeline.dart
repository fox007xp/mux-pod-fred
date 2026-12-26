// session-runtime 的拆分归属（arbitration §5，超过 450 行时的指定拆分处）。
//
// 帧节流（16ms）与视图应用（`_scheduleUpdate` / `_applyUpdate` /
// `_applyBufferedUpdate`）。这里是唯一写入 viewNotifier 的路径
// （C1/C9：首次光标定位与后续跟随滚动统一走 view-input port）。
//
// 对 P8 阶段被销毁 notifier 的引用由 `SessionRuntimeController` 持有的
// 本 controller 不直接操作 viewNotifier，而由 `SessionViewPipeline`
// 提供写入接口（避免多处重复持有写状态）。
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../../services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import 'session_env.dart';
import 'session_models.dart';

/// 考虑跳帧情况的更新调度器（迁自原 L2954-3105）。
/// 唯一拥有视图写入权的画面状态接口（供 pipeline 无需引用 runtime 即可调用的最小接口）。
class MutableViewState {
  MutableViewState(this.viewNotifier);

  final ValueNotifier<TerminalViewData> viewNotifier;
}

class SessionViewPipeline {
  SessionViewPipeline(
    this.env,
    this.view, {
    required this.input,
    required bool Function() hasInitialScrolled,
    required void Function(bool) setHasInitialScrolled,
  }) : _hasInitialScrolled = hasInitialScrolled,
       _setHasInitialScrolled = setHasInitialScrolled;

  final SessionEnv env;
  final MutableViewState view;

  /// NG-3：首次光标滚动的持有字段统一归 runtime 侧一个字段
  /// （切换模式时把标志位统一置为 false）。
  final bool Function() _hasInitialScrolled;
  final void Function(bool) _setHasInitialScrolled;

  /// view-input port（C1 scrollToCaret / followToBottom / shouldFollowBottom）。
  final SessionInputPort input;

  // ---- 帧节流（原位置 L515-528）----
  static const Duration _minFrameInterval = Duration(milliseconds: 16);
  DateTime _lastFrameTime = DateTime.now();
  bool _pendingUpdate = false;
  String _pendingContent = '';

  /// 以节流方式调度更新（`_scheduleUpdate`）。
  ///
  /// [hyperlinks]（herdr OSC 8 超链接实验功能）与 [caret] 一样
  /// 并行写入 pending 并应用。新增参数类型不使用 `dynamic`，而显式标注
  /// 用 `[PaneHyperlinks]?` 标注类型。
  void scheduleUpdate(
    String content, {
    Object? targetIdentity,
    dynamic caret,
    PaneHyperlinks? hyperlinks,
  }) {
    _pendingContent = content;

    // C9：pending 写入 root State（PendingViewStore）（避免双重持有）。
    env.pendingStore.pendingTargetIdentity = targetIdentity;
    env.pendingStore.pendingCaret = caret;
    env.pendingStore.pendingHyperlinks = hyperlinks;

    // 若已有排队的更新则不做处理
    if (_pendingUpdate) return;

    final now = DateTime.now();
    final elapsed = now.difference(_lastFrameTime);

    if (elapsed >= _minFrameInterval) {
      // 距上次更新已过了足够时间，立即执行更新
      _applyUpdate();
    } else {
      // 跳帧处理：推迟到下一帧更新
      _pendingUpdate = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!env.host.isMounted || env.host.isDisposed) return;
        _pendingUpdate = false;
        _applyUpdate();
      });
    }
  }

  /// 应用挂起的更新（通过 `_applyUpdate`，遵循 C1/C9）。
  void _applyUpdate() {
    if (!env.host.isMounted || env.host.isDisposed) return;
    // A3 改：核对节流等待期间显示目标是否已改变。
    if (!env.herdr.isCurrentTargetIdentity(
      env.pendingStore.pendingTargetIdentity,
    )) {
      return;
    }
    _lastFrameTime = DateTime.now();
    view.viewNotifier.value = view.viewNotifier.value.copyWith(
      content: _pendingContent,
      caret: env.pendingStore.pendingCaret as dynamic,
      hyperlinks: env.pendingStore.pendingHyperlinks,
    );

    // 首次收到内容时自动滚动到底部（TERM-SCROLL-004）
    if (!_hasInitialScrolled() && _pendingContent.isNotEmpty) {
      _setHasInitialScrolled(true);
      input.scrollToCaret();
    } else if (_hasInitialScrolled() &&
        input.isNormalMode &&
        !input.isUserScrollDragging &&
        input.shouldFollowBottom) {
      // Issue #87：跟随固定在底部（或锁定）状态下的内容更新。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (env.host.isMounted && !env.host.isDisposed) {
          input.followToBottom();
        }
      });
    }
  }

  /// 应用选择模式期间暂存的缓冲更新（`_applyBufferedUpdate`·C7 三层契约）。
  ///
  /// 缓冲保存（takeBufferedUpdate）与丢弃判定（herdr API）由 view-input
  /// 的三层契约。此处作为辅助工具，接收从 view-input 取来的值
  /// 传给 scheduleUpdate。
  void applyBufferedUpdate() {
    final buffered = env.input.takeBufferedUpdate();
    if (buffered == null) return;
    scheduleUpdate(
      buffered.content,
      targetIdentity: buffered.targetIdentity,
      caret: buffered.caret,
      hyperlinks: buffered.hyperlinks as PaneHyperlinks?,
    );
  }
}
