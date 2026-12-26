import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../services/tmux/pane_navigator.dart';
import 'ansi_link_probe.dart';
import 'ansi_terminal_model.dart';
import 'ansi_terminal_overlays.dart';

/// 终端视图树组合（P3-2，无状态）。
///
/// ListView 构建、水平滚动、各模式包装（scrollSend / zoom /
/// select / normal）全部按与现有 build 相同的树形结构与 Key 复现。
/// [AnsiLineRow] 的创建由 [rowBuilder] 传入。
class AnsiTerminalView extends StatelessWidget {
  const AnsiTerminalView({
    super.key,
    required this.verticalController,
    required this.padding,
    required this.physics,
    required this.itemCount,
    required this.itemExtent,
    required this.rowBuilder,
    required this.needsHorizontalScroll,
    required this.terminalWidth,
    required this.viewportHeight,
    required this.horizontalController,
    required this.mode,
    required this.isSelectMode,
    required this.zoomEnabled,
    required this.backgroundColor,
    required this.currentScale,
    required this.focusNode,
    required this.onKeyEvent,
    required this.onTap,
    required this.onLongPressStart,
    required this.onLongPressMoveUpdate,
    required this.onLongPressEnd,
    required this.onScaleStart,
    required this.onScaleUpdate,
    required this.onScaleEnd,
    required this.onScrollSendDragStart,
    required this.onScrollSendDragUpdate,
    required this.onScrollSendDragEnd,
    required this.onPointerDown,
    required this.onPointerUp,
    required this.onPointerCancel,
    required this.isLongPressing,
    required this.lastSwipeDirection,
    required this.isTwoFingerPanning,
    required this.twoFingerSwipeResult,
    required this.twoFingerPanDelta,
    required this.navigableDirections,
    this.probeRegistry,
    this.onLinkTap,
    this.onLinkProbeTap,
    this.selectionBar,
    this.selectionHandles = const <Widget>[],
    this.onSelectionCancel,
    this.onLongPressCancel,
    this.viewStackKey,
  });

  final ScrollController verticalController;
  final EdgeInsets padding;
  final ScrollPhysics physics;
  final int itemCount;
  final double itemExtent;
  final Widget Function(BuildContext, int) rowBuilder;
  final bool needsHorizontalScroll;
  final double terminalWidth;
  final double viewportHeight;
  final ScrollController horizontalController;

  final TerminalMode mode;
  final bool isSelectMode;
  final bool zoomEnabled;
  final Color backgroundColor;
  final double currentScale;

  final FocusNode focusNode;
  final KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent;
  final VoidCallback? onTap;
  final GestureLongPressStartCallback onLongPressStart;
  final GestureLongPressMoveUpdateCallback onLongPressMoveUpdate;
  final GestureLongPressEndCallback onLongPressEnd;
  final GestureScaleStartCallback onScaleStart;
  final GestureScaleUpdateCallback onScaleUpdate;
  final GestureScaleEndCallback onScaleEnd;
  final GestureDragStartCallback onScrollSendDragStart;
  final GestureDragUpdateCallback onScrollSendDragUpdate;
  final GestureDragEndCallback onScrollSendDragEnd;
  final VoidCallback onPointerDown;
  final VoidCallback onPointerUp;
  final VoidCallback onPointerCancel;

  final bool isLongPressing;
  final String? lastSwipeDirection;
  final bool isTwoFingerPanning;
  final SwipeDirection? twoFingerSwipeResult;
  final Offset twoFingerPanDelta;
  final Map<SwipeDirection, bool>? navigableDirections;

  /// select 模式的链接点击解析注册表（Issue #61、Phase 5 #15）。
  ///
  /// 通过行 widget（AnsiLineRow）注册的解析器获取点击位置的 url。
  /// 为 null（且 [onLinkProbeTap] 也未接线）时不放置探针，
  /// 保持原有行为。
  final AnsiLinkProbeRegistry? probeRegistry;

  /// select 模式下链接解析后的启动协调器委托目标（#15）。
  ///
  /// 在 [probeRegistry] 直连方式（由本 widget 内部 resolveUrl → 委托）下
  /// 使用。参数 url String 不可为 null、同步（内部异步执行）、
  /// 失败时不抛异常、副作用在协调器侧（§L4 协调器行）。
  final void Function(String url)? onLinkTap;

  /// 文本选择完成（松手）后显示的操作条（复制 / 取消）；null = 不显示。
  final Widget? selectionBar;

  /// 选区端点手柄（画在列表上层，Positioned 列表）。
  final List<Widget> selectionHandles;

  /// 选择模式下轻点终端时清除选区。
  final VoidCallback? onSelectionCancel;

  /// 承载列表与操作条的 Stack 的 key（手柄坐标换算用）。
  final GlobalKey? viewStackKey;

  /// 指针被系统取消时重置进行中的长按 / 选字（框架不会回调 onLongPressEnd）。
  final VoidCallback? onLongPressCancel;

  /// 探针检测到点击后的已合成委托目标（global 位置、#15）。
  ///
  /// 未接线时回退到本 widget 内部的注册表直连方式。
  /// 参数：点击的 global 位置不可为 null、同步、失败时不抛异常并当作 url 未解析
  /// （null）吞掉、无副作用（不含解析后的协调器调用）
  /// （§L4 探针行）。两种方式不会同时接线，以防重复启动。
  final void Function(Offset globalPosition)? onLinkProbeTap;

  /// 探针检测到的点击的解析与委托（Phase 5 #15）。
  ///
  /// [onLinkProbeTap] 已接线时委托给合成目标（解析由调用方负责，
  /// 防止重复启动）。未接线时从 [probeRegistry] 解析并交给 [onLinkTap]
  /// （url 未解析时吞掉，不崩溃）。
  void _handleProbeTap(Offset globalPosition) {
    if (onLinkProbeTap != null) {
      onLinkProbeTap!(globalPosition);
      return;
    }
    final registry = probeRegistry;
    if (registry != null) {
      final url = registry.resolveUrl(globalPosition);
      if (url != null) {
        onLinkTap?.call(url);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 支持虚拟滚动的 ListView.builder
    Widget listWidget = ListView.builder(
      controller: verticalController,
      // 仅在内容不足时添加用于底部对齐的顶部内边距。
      // scrollSend 完全禁用本地滚动（D5：仅向应用发送的模式）。
      padding: padding,
      physics: physics,
      itemCount: itemCount,
      // 使用固定行高加速滚动计算
      itemExtent: itemExtent,
      // 自动添加 RepaintBoundary
      addRepaintBoundaries: true,
      itemBuilder: rowBuilder,
    );

    // 需要水平滚动时
    if (needsHorizontalScroll) {
      listWidget = SingleChildScrollView(
        controller: horizontalController,
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        child: SizedBox(
          width: terminalWidth,
          height: viewportHeight,
          child: listWidget,
        ),
      );
    }

    // scrollSend：把单指拖动识别器放在 zoom 识别器的「内侧（更深的 hit-test）」
    // （B5 实测：放外侧时 gesture arena 竞争会导致连续 Update 丢失，
    // 放内侧则与 ListView 一样由单指拖动先胜出）。
    // 不放置 onTap（实测 B5：点击识别器会让拖动的连续 Update 丢失）。
    // 双指操作通过 Listener 监视指针数量来抑制（M5）。
    if (mode == TerminalMode.scrollSend) {
      listWidget = Listener(
        onPointerDown: (_) => onPointerDown(),
        onPointerUp: (_) => onPointerUp(),
        onPointerCancel: (_) => onPointerCancel(),
        child: GestureDetector(
          key: const ValueKey('terminal-scroll-send-gesture'),
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: onScrollSendDragStart,
          onVerticalDragUpdate: onScrollSendDragUpdate,
          onVerticalDragEnd: onScrollSendDragEnd,
          child: listWidget,
        ),
      );
    }

    // 双指捏合缩放 + 双指滑动（所有模式保留、L0-a #5）
    // ※ scrollSend 期间禁用 zoom 识别器（Phase 3 #6 分支、B5 实测）：
    //   widget 测试确认：`_EagerScaleGestureRecognizer` 参与 gesture arena 后，
    //   单指拖动的连续 Update 会丢失，导致发送 tick 不足
    //   （竞争实测 = 禁用分支的适用条件、L0-a #5）。
    //   scrollSend 期间的缩放请先退出该模式再进行。
    if (zoomEnabled && mode != TerminalMode.scrollSend) {
      // 用 RawGestureDetector 在检测到双指时强制赢得 gesture arena
      listWidget = RawGestureDetector(
        key: const ValueKey('terminal-two-finger-gesture'),
        gestures: <Type, GestureRecognizerFactory>{
          _EagerScaleGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _EagerScaleGestureRecognizer
              >(() => _EagerScaleGestureRecognizer(), (
                _EagerScaleGestureRecognizer instance,
              ) {
                instance
                  ..onStart = onScaleStart
                  ..onUpdate = onScaleUpdate
                  ..onEnd = onScaleEnd;
              }),
        },
        child: Transform.scale(
          scale: currentScale,
          alignment: Alignment.topLeft,
          child: listWidget,
        ),
      );
    }

    // select 模式：历史浏览 + 应用自实现的文本选择（长按即选字）。
    // 不使用 Flutter 标准的 SelectionArea：在本项目的 Flutter 版本中，
    // ListView 内的长按选字会因位置不同而不成立。
    if (isSelectMode) {
      Widget selectWidget = _PrimaryPointerCancelListener(
        onCancel: onLongPressCancel,
        child: GestureDetector(
          key: const ValueKey('terminal-select-gesture'),
          onTap: onSelectionCancel,
          onLongPressStart: onLongPressStart,
          onLongPressMoveUpdate: onLongPressMoveUpdate,
          onLongPressEnd: onLongPressEnd,
          child: listWidget,
        ),
      );
      // select 模式的链接点击探针（🤝#3、Phase 5 #15）：用不参与 gesture arena
      // 的原生指针监听器，把「未超过 slop、未达到长按时长的 down→up」
      // 判定为点击，并从行 widget 注册的 RenderParagraph 解析出
      // 命中位置的 url 交给启动协调器。长按选择与拖动
      // 选择不在检测范围。registry 与合成目标都
      // 未接线时不放置探针，保持原有行为。
      if (probeRegistry != null || onLinkProbeTap != null) {
        selectWidget = AnsiSelectModeTapProbe(
          onTapUp: _handleProbeTap,
          child: selectWidget,
        );
      }
      // 操作条放在探针之外（上层）：避免按下时解析到下方行的链接。
      // Stack 无论有没有操作条都始终夹一层：树形结构变化会导致
      // 列表重建，滚动位置回到顶部。
      selectWidget = Stack(
        key: viewStackKey,
        clipBehavior: Clip.none,
        children: [
          selectWidget,
          ...selectionHandles,
          // 操作条在手柄之上：两者重叠时按钮仍可点。
          if (selectionBar != null)
            Positioned(
              top: 8,
              left: 0,
              right: 0,
              child: Center(child: selectionBar!),
            ),
        ],
      );
      return Container(color: backgroundColor, child: selectWidget);
    }

    // scrollSend 模式：仅用于向应用发送滚动（D5）。
    // - 禁用本地滚动（NeverScrollableScrollPhysics，已在上方应用）
    // - 无文本选择（不放置 SelectionArea）
    // - 禁用长按+滑动（不放置 longPress 处理器）
    // - 禁用双指滑动（_onScaleEnd 守卫 + 指针数量监视，M5；捏合缩放保留）
    // - 添加 Focus（用于物理键盘 PgUp/PgDn 发送；目前只在 normal 分支）
    // - 单指拖动 → 换算为 tick → 经 onScrollSendTicks 交给 TerminalScreen
    if (mode == TerminalMode.scrollSend) {
      return Container(
        color: backgroundColor,
        child: Focus(
          focusNode: focusNode,
          autofocus: true,
          onKeyEvent: onKeyEvent,
          child: listWidget,
        ),
      );
    }

    // normal 模式：处理键盘输入
    // 支持长按+滑动输入方向键
    return Focus(
      focusNode: focusNode,
      autofocus: true,
      onKeyEvent: onKeyEvent,
      child: _PrimaryPointerCancelListener(
        onCancel: onLongPressCancel,
        child: GestureDetector(
          key: const ValueKey('terminal-input-gesture'),
          onTap: () {
            focusNode.requestFocus();
            onTap?.call();
          },
          onLongPressStart: onLongPressStart,
          onLongPressMoveUpdate: onLongPressMoveUpdate,
          onLongPressEnd: onLongPressEnd,
          child: Stack(
            key: viewStackKey,
            clipBehavior: Clip.none,
            children: [
              Container(color: backgroundColor, child: listWidget),
              // 长按+滑动浮层
              if (isLongPressing)
                AnsiSwipeOverlay(
                  isLongPressing: isLongPressing,
                  lastSwipeDirection: lastSwipeDirection,
                ),
              // 双指滑动浮层
              if (isTwoFingerPanning || twoFingerSwipeResult != null)
                AnsiTwoFingerOverlay(
                  twoFingerSwipeResult: twoFingerSwipeResult,
                  isTwoFingerPanning: isTwoFingerPanning,
                  panDelta: twoFingerPanDelta,
                  navigableDirections: navigableDirections,
                ),
              // 选区端点手柄
              ...selectionHandles,
              // 选字完成后的操作条（复制 / 取消）：在手柄之上，重叠时仍可点
              if (selectionBar != null)
                Positioned(
                  top: 8,
                  left: 0,
                  right: 0,
                  child: Center(child: selectionBar!),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 只有首个指针（第一根手指）被取消时才调用 [onCancel]。
///
/// 第二根手指被取消时，不会中断第一根手指的长按 / 选字。
class _PrimaryPointerCancelListener extends StatefulWidget {
  const _PrimaryPointerCancelListener({
    required this.onCancel,
    required this.child,
  });

  final VoidCallback? onCancel;
  final Widget child;

  @override
  State<_PrimaryPointerCancelListener> createState() =>
      _PrimaryPointerCancelListenerState();
}

class _PrimaryPointerCancelListenerState
    extends State<_PrimaryPointerCancelListener> {
  int? _primaryPointer;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) => _primaryPointer ??= event.pointer,
      onPointerUp: (event) {
        if (event.pointer == _primaryPointer) _primaryPointer = null;
      },
      onPointerCancel: (event) {
        if (event.pointer != _primaryPointer) return;
        _primaryPointer = null;
        widget.onCancel?.call();
      },
      child: widget.child,
    );
  }
}

/// 检测到两根及以上手指时强制赢得 gesture arena 的 ScaleGestureRecognizer。
///
/// 普通的 ScaleGestureRecognizer 会在 arena 中输给内部 SingleChildScrollView 的
/// HorizontalDragGestureRecognizer。
/// 本类在检测到双指时把 rejectGesture() 覆写为 acceptGesture()，
/// 强制赢得 arena。单指时仍用 super.rejectGesture() 按通常方式
/// 让给 ScrollView，因此单指滚动不受影响。
class _EagerScaleGestureRecognizer extends ScaleGestureRecognizer {
  int _pointerCount = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointerCount++;
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointerCount = (_pointerCount - 1).clamp(0, 99);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_pointerCount >= 2) {
      acceptGesture(pointer);
    } else {
      super.rejectGesture(pointer);
    }
  }

  @override
  void dispose() {
    _pointerCount = 0;
    super.dispose();
  }
}
