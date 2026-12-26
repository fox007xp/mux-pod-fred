import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../../../services/tmux/pane_navigator.dart';
import 'ansi_terminal_model.dart';
import 'terminal_zoom.dart';

/// 触控手势状态机（双指缩放、双指平移/滑动、长按+滑动、
/// scrollSend 拖动 tick 换算）的唯一状态持有者（P3-2）。
///
/// Widget 属性（模式、各类回调、是否可导航）不
/// 做缓存，全部通过 [AnsiGestureHost] 的 getter 实时读取
/// （避免重犯 P2 critique §1.1 的运行时 prop 固化问题）。
class AnsiGestureEngine {
  /// State 的操作面与通知 API。
  final AnsiGestureHost host;

  /// 长按+滑动用的状态
  bool _isLongPressing = false;
  Offset? _longPressStartPosition;
  String? _lastSwipeDirection;
  static const double _swipeThreshold = 30.0;

  /// 文本选择（长按不动 → 拖动选中）的状态。
  bool _isSelecting = false;
  bool _swipedDuringPress = false;
  Timer? _selectionHoldTimer;

  /// 长按识别后还要按住不动多久才进入选字（期间滑动则视为方向键）。
  static const Duration _selectionHoldDelay = Duration(milliseconds: 350);

  /// 长按被抑制（正在拖动选区手柄）：外层长按识别器照常触发，但不做任何事。
  bool _longPressSuppressed = false;

  /// 双指手势的模式（按手指移动方向判定，锁定到手势结束）
  TwoFingerGesture _twoFingerMode = TwoFingerGesture.undetermined;
  Offset _twoFingerPanStart = Offset.zero;
  Offset _twoFingerPanDelta = Offset.zero;
  bool _isTwoFingerPanning = false;
  SwipeDirection? _twoFingerSwipeResult;
  static const double _twoFingerSwipeThreshold = 50.0;
  static const Duration _edgeFlashDuration = Duration(milliseconds: 400);

  /// 当前缩放倍率
  double _currentScale = 1.0;

  /// 双指缩放开始时的倍率
  double _baseScale = 1.0;

  /// scrollSend 拖动的小数 tick 累积（M2，用于 ±25% 迟滞）。
  double _scrollTickFraction = 0;

  /// scrollSend 中终端区域的活动指针数（M5，用于抑制双指平移）。
  int _activePointers = 0;

  AnsiGestureEngine({required this.host});

  /// 当前缩放倍率
  double get currentScale => _currentScale;

  /// 重置缩放
  void resetZoom() {
    _currentScale = 1.0;
    _baseScale = 1.0;
    host.notifyChanged();
    host.onZoomChanged?.call(1.0);
  }

  // === 双指缩放 + 双指滑动处理 ===

  void onScaleStart(ScaleStartDetails details) {
    _baseScale = _currentScale;
    _twoFingerPanStart = details.focalPoint;
    _twoFingerPanDelta = Offset.zero;
    _isTwoFingerPanning = false;
    _twoFingerMode = TwoFingerGesture.undetermined;
  }

  void onScaleUpdate(ScaleUpdateDetails details) {
    // 单指拖动交给滚动处理
    if (details.pointerCount <= 1) return;

    // 模式已确定 → 直接处理
    if (_twoFingerMode == TwoFingerGesture.zoom) {
      _applyZoom(details);
      return;
    }
    if (_twoFingerMode == TwoFingerGesture.pan) {
      _twoFingerPanDelta = details.focalPoint - _twoFingerPanStart;
      host.notifyChanged();
      return;
    }

    // 模式未确定 → 用 details.scale 和焦点移动量判定
    _twoFingerPanDelta = details.focalPoint - _twoFingerPanStart;
    _twoFingerMode = classifyTwoFingerGesture(
      scale: details.scale,
      focalTravel: _twoFingerPanDelta.distance,
    );
    switch (_twoFingerMode) {
      case TwoFingerGesture.zoom:
        _isTwoFingerPanning = false;
        _applyZoom(details);
      case TwoFingerGesture.pan:
        _isTwoFingerPanning = true;
        host.notifyChanged();
      case TwoFingerGesture.undetermined:
        break;
    }
  }

  void _applyZoom(ScaleUpdateDetails details) {
    final newScale = (_baseScale * details.scale).clamp(0.5, 5.0);
    if (newScale != _currentScale) {
      _currentScale = newScale;
      host.notifyChanged();
      host.onZoomChanged?.call(newScale);
    }
  }

  void onScaleEnd(ScaleEndDetails details) {
    final wasPanning = _isTwoFingerPanning;
    final wasZooming = _twoFingerMode == TwoFingerGesture.zoom;
    _isTwoFingerPanning = false;
    _twoFingerMode = TwoFingerGesture.undetermined;

    // 缩放确定：把预览倍率写入持久化的 zoomFactor，并重置变换
    if (wasZooming) {
      _commitZoom();
      return;
    }
    if (!wasPanning) return;

    // M5：scrollSend 中禁用双指滑动（切换 pane）。
    // 为避免与发送拖动（单指）产生手势冲突。双指缩放
    // （上面的 wasZooming 分支）在所有模式下都保留（L0-a #5）。
    final direction = host.mode == TerminalMode.scrollSend
        ? null
        : PaneNavigator.detectSwipeDirection(
            _twoFingerPanDelta,
            threshold: _twoFingerSwipeThreshold,
          );

    if (direction != null) {
      final canNavigate = host.navigableDirections?[direction] ?? true;
      if (canNavigate) {
        host.onTwoFingerSwipe?.call(direction);
        HapticFeedback.mediumImpact();
      } else {
        _showEdgeFlash(direction);
      }
    }
    _twoFingerPanDelta = Offset.zero;
    host.notifyChanged();
  }

  /// 双指缩放确定。写入持久化的缩放倍率 zoomFactor（所有模式通用）。
  /// AutoResize 时 terminal_screen 会监听 zoomFactor 变化，按生效字号
  /// 重新适配（reflow）tmux pane。其他情况只改绘制倍率。
  void _commitZoom() {
    final scale = _currentScale;
    _currentScale = 1.0;
    _baseScale = 1.0;
    host.commitZoom(scale);
  }

  void _showEdgeFlash(SwipeDirection direction) {
    HapticFeedback.heavyImpact();
    _twoFingerSwipeResult = direction;
    host.notifyChanged();
    Future.delayed(_edgeFlashDuration, () {
      if (host.isMounted) {
        _twoFingerSwipeResult = null;
        host.notifyChanged();
      }
    });
  }

  // === 长按+滑动处理 ===

  /// 抑制 / 解除抑制外层长按（手柄按下时抑制，拖动结束或选区清除时解除）。
  void setLongPressSuppressed(bool value) => _longPressSuppressed = value;

  void onLongPressStart(LongPressStartDetails details) {
    if (_longPressSuppressed) return;
    _isLongPressing = true;
    _longPressStartPosition = details.localPosition;
    _lastSwipeDirection = null;
    _swipedDuringPress = false;
    host.notifyChanged();
    HapticFeedback.lightImpact();

    _selectionHoldTimer?.cancel();
    _selectionHoldTimer = null;
    if (host.onSelectionStart == null) return;
    if (host.mode == TerminalMode.select) {
      // 选择模式：长按即直接进入选字（不与方向键冲突）。
      _beginSelection(details.globalPosition);
      return;
    }
    // 普通模式：稍按住不动才进入选字，给"长按后滑动=方向键"留出窗口。
    final startPosition = details.globalPosition;
    _selectionHoldTimer = Timer(_selectionHoldDelay, () {
      _selectionHoldTimer = null;
      if (!_isLongPressing || _swipedDuringPress || !host.isMounted) return;
      _beginSelection(startPosition);
    });
  }

  void _beginSelection(Offset globalPosition) {
    _isSelecting = true;
    HapticFeedback.selectionClick();
    host.onSelectionStart?.call(globalPosition);
  }

  void onLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (!_isLongPressing || _longPressStartPosition == null) return;

    if (_isSelecting) {
      host.onSelectionUpdate?.call(details.globalPosition);
      return;
    }

    final delta = details.localPosition - _longPressStartPosition!;
    String? direction;

    // 检测到超过阈值的方向
    if (delta.dx.abs() > delta.dy.abs()) {
      // 水平方向
      if (delta.dx > _swipeThreshold) {
        direction = 'Right';
      } else if (delta.dx < -_swipeThreshold) {
        direction = 'Left';
      }
    } else {
      // 垂直方向
      if (delta.dy > _swipeThreshold) {
        direction = 'Down';
      } else if (delta.dy < -_swipeThreshold) {
        direction = 'Up';
      }
    }

    if (direction != null) {
      _swipedDuringPress = true;
      _selectionHoldTimer?.cancel();
      _selectionHoldTimer = null;
      _lastSwipeDirection = direction;
      host.notifyChanged();
      host.onArrowSwipe?.call(direction);
      HapticFeedback.selectionClick();
      // 重置起点以支持连续滑动
      _longPressStartPosition = details.localPosition;
      // 稍后重置高亮
      Future.delayed(const Duration(milliseconds: 150), () {
        if (host.isMounted && _isLongPressing) {
          _lastSwipeDirection = null;
          host.notifyChanged();
        }
      });
    }
  }

  void onLongPressEnd(LongPressEndDetails details) {
    _selectionHoldTimer?.cancel();
    _selectionHoldTimer = null;
    if (_isSelecting) {
      _isSelecting = false;
      host.onSelectionEnd?.call();
    }
    _isLongPressing = false;
    _longPressStartPosition = null;
    _lastSwipeDirection = null;
    host.notifyChanged();
  }

  // === 浮层展示用的状态 getter ===

  bool get isLongPressing => _isLongPressing;

  /// 选字进行中（长按不动已判定、尚未松手）。
  bool get isSelecting => _isSelecting;

  /// 丢弃进行中的长按 / 选字状态（指针被系统取消、模式切换时）。
  ///
  /// 指针被取消时框架不会回调 [onLongPressEnd]，不重置的话定时器会在没有
  /// 手指的情况下进入选字，之后的长按滑动也不再发方向键。
  void cancelLongPress() {
    _selectionHoldTimer?.cancel();
    _selectionHoldTimer = null;
    if (_isSelecting) {
      _isSelecting = false;
      host.onSelectionEnd?.call();
    }
    _isLongPressing = false;
    _longPressStartPosition = null;
    _lastSwipeDirection = null;
    _swipedDuringPress = false;
    host.notifyChanged();
  }

  /// 释放内部定时器。
  void dispose() {
    _selectionHoldTimer?.cancel();
    _selectionHoldTimer = null;
  }

  String? get lastSwipeDirection => _lastSwipeDirection;
  bool get isTwoFingerPanning => _isTwoFingerPanning;
  SwipeDirection? get twoFingerSwipeResult => _twoFingerSwipeResult;
  Offset get twoFingerPanDelta => _twoFingerPanDelta;

  // === scrollSend 指针监视（M5） ===

  void pointerDown() {
    _activePointers++;
  }

  void pointerUp() {
    _activePointers--;
  }

  void pointerCancel() {
    _activePointers--;
  }

  // === scrollSend 拖动处理（D5、M2） ===

  void onScrollSendDragStart(DragStartDetails details) {
    _scrollTickFraction = 0;
  }

  void onScrollSendDragUpdate(DragUpdateDetails details) {
    if (host.lineHeight <= 0) return;
    // M5：两指及以上的操作不当作发送拖动（防止双指平移
    // 造成误发送。scrollSend 中禁用切换 pane）。
    if (_activePointers > 1) return;
    // 1 tick = 行高 × 1.5（M2）。向上拖动（delta.dy < 0）= 发送向上滚动
    // （ticks > 0）。累积 tick 通知给 TerminalScreen 侧（合并发送）。
    final tickHeight = host.lineHeight * 1.5;
    final deltaTicks = -details.delta.dy / tickHeight;
    final ticks = _emitScrollTicks(deltaTicks);
    if (ticks != 0) {
      host.onScrollSendTicks?.call(ticks);
    }
  }

  void onScrollSendDragEnd(DragEndDetails details) {
    _scrollTickFraction = 0;
  }

  /// tick 累积 + ±25% 迟滞（防抖动误发送，M2）。
  ///
  /// 仅在方向反转时，若新方向的移动不足 0.25 tick 则忽略（死区），
  /// 达到 0.25 tick 以上才判定反转并重置小数部分。只返回整数部分，
  /// 小数部分保存在 [_scrollTickFraction]。
  int _emitScrollTicks(double deltaTicks) {
    if (deltaTicks == 0) return 0;
    final sameDirection =
        _scrollTickFraction == 0 || _scrollTickFraction.sign == deltaTicks.sign;
    if (!sameDirection) {
      if (deltaTicks.abs() < 0.25) return 0;
      _scrollTickFraction = 0;
    }
    _scrollTickFraction += deltaTicks;
    final whole = _scrollTickFraction.truncate();
    _scrollTickFraction -= whole.toDouble();
    return whole;
  }
}

/// [AnsiGestureEngine] 从 State 读取的宿主接口。
abstract class AnsiGestureHost {
  /// 当前操作模式（实时读取）。
  TerminalMode get mode;

  /// 双指缩放是否可用（实时读取）。
  bool get zoomEnabled;

  /// 各方向上是否存在 pane 的映射（实时读取）。
  Map<SwipeDirection, bool>? get navigableDirections;

  /// 双指滑动切换 pane 时的回调（实时读取）。
  void Function(SwipeDirection direction)? get onTwoFingerSwipe;

  /// 长按+滑动输入方向键时的回调（实时读取）。
  void Function(String direction)? get onArrowSwipe;

  /// 选字开始（长按不动、选择模式长按）时的回调（global 位置，实时读取）。
  void Function(Offset globalPosition)? get onSelectionStart;

  /// 选字拖动时的回调（global 位置，实时读取）。
  void Function(Offset globalPosition)? get onSelectionUpdate;

  /// 选字松手时的回调（实时读取）。
  VoidCallback? get onSelectionEnd;

  /// scrollSend 拖动累积 tick 的通知回调（实时读取）。
  void Function(int ticks)? get onScrollSendTicks;

  /// 缩放倍率变化时的回调（实时读取）。
  void Function(double scale)? get onZoomChanged;

  /// 行高（用于 tick 换算，实时读取）。
  double get lineHeight;

  /// State 是否存活（= mounted）。
  bool get isMounted;

  /// 通知状态变化（= State 的 setState）。
  void notifyChanged();

  /// 双指缩放确定：写入持久化的 zoomFactor（更新 settingsProvider）并
  /// 调用 onZoomChanged(1.0)，重建由 State 侧负责。
  void commitZoom(double scale);
}
