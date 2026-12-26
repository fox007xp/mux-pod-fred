import 'dart:async';

import 'caret_blink_controller.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/terminal_display_provider.dart';
import '../../../services/backend/domain/pane_frame_reader.dart';
import '../../../services/herdr/hyperlink/scrollback_link_cache.dart';
import '../../../services/terminal/ansi_parser.dart' show ParsedLine;
import '../../../services/terminal/font_calculator.dart';
import '../../../services/terminal/terminal_font_styles.dart';
import '../../../services/tmux/pane_navigator.dart';
import 'ansi_display_model.dart';
import 'ansi_gesture_engine.dart';
import 'ansi_key_composer.dart';
import 'ansi_key_input_engine.dart';
import 'ansi_line_row.dart';
import 'ansi_link_probe.dart';
import 'ansi_scroll_driver.dart';
import 'ansi_terminal_model.dart';
import 'ansi_terminal_view.dart';
import 'ansi_text_selection.dart';
import 'herdr_hyperlink_reconciler.dart';
import 'herdr_scrollback_hyperlink_overlay.dart';
import 'terminal_zoom.dart';

export 'ansi_terminal_model.dart' show KeyInputEvent, TerminalMode;

/// ANSI 文本显示组件
///
/// 以 ANSI 颜色显示 capture-pane -e 的输出。
/// 使用 RichText/SelectableText，去掉对 xterm 的依赖。
class AnsiTextView extends ConsumerStatefulWidget {
  /// 要显示的 ANSI 文本
  final String text;

  /// pane 的字符宽度
  final int paneWidth;

  /// pane 的字符高度
  final int paneHeight;

  /// 按键输入回调
  final void Function(KeyInputEvent)? onKeyInput;

  /// 背景色
  final Color backgroundColor;

  /// 前景色
  final Color foregroundColor;

  /// 操作模式
  final TerminalMode mode;

  /// 是否启用双指缩放
  final bool zoomEnabled;

  /// 缩放比例变化时的回调
  final void Function(double scale)? onZoomChanged;

  /// 外部传入的垂直滚动控制器（可选）
  final ScrollController? verticalScrollController;

  /// 光标 X 位置（0-based）
  final int cursorX;

  /// 光标 Y 位置（0-based，以 pane 顶部为基准）
  final int cursorY;

  /// herdr 的光标信息（Phase 4）。
  ///
  /// 为 null 时按原样绘制 [cursorX] / [cursorY]（tmux 等）。
  /// 非 null 时，[PaneCaret.visible] == false、位置未知（x/y 为 null）、
  /// 越界（超出 frame 尺寸）这几种情况**都不绘制光标**（不回退到原有的
  /// cursorX/cursorY。用 nullable 区分「观测到 `cursor: null`」与合法的
  /// `(0,0)`）。坐标换算（[FontCalculator]
  /// 计算全角单元格与行尾偏移）与 [cursorX] / [cursorY]
  /// 走同一条路径。
  final PaneCaret? caret;

  /// herdr 普通显示的链接信息。
  ///
  /// 为 null 时不做叠加（只显示解析器得到的 OSC 8，与既有行为
  /// 一致）。[mode] 为 [TerminalMode.select]（滚动模式）期间，
  /// 不管该字段的值如何都不做叠加（滚动模式中
  /// 不叠加普通显示的 viewport 链接，而是切换到另一条路径的
  /// `ScrollbackLinkCache`）。
  final PaneHyperlinks? herdrHyperlinks;

  /// herdr 滚动模式的链接缓存。
  ///
  /// 只在 [mode] 为 [TerminalMode.select] 时引用。为 `null` 时
  /// 不做叠加（未获取、功能关闭、非 herdr backend 等）。
  /// 世代守卫（与 [currentScrollbackSnapshotIdentity] 的 identity、
  /// generation 校验。identity 用 `==` 比较）在 [AnsiTextViewState]
  /// 侧进行（`herdr_scrollback_hyperlink_overlay.dart`）。
  final ScrollbackLinkCache? scrollbackLinkCache;

  /// 当前滚动模式的快照 identity。
  ///
  /// 与 `TerminalScrollFollowController.currentSnapshotIdentity` 形式相同。
  /// 若与 [scrollbackLinkCache] 的 identity、generation 之一都不一致，
  /// 则不叠加（避免把快照替换后的结果混进显示）。
  final ({Object? identity, int generation})? currentScrollbackSnapshotIdentity;

  /// 长按+滑动输入方向键时的回调
  /// direction: 'Up', 'Down', 'Left', 'Right'
  final void Function(String direction)? onArrowSwipe;

  /// 双指滑动切换 pane 时的回调
  final void Function(SwipeDirection direction)? onTwoFingerSwipe;

  /// scrollSend 模式下拖动累计 tick 的通知回调（M2、D5）。
  ///
  /// `ticks > 0` = 发送向上滚动、`ticks < 0` = 发送向下滚动。
  /// 1 tick = 行高 × 1.5（以 `_lineHeight` 为基准，±25% 迟滞）。
  /// 为 null 时不通知。
  // inventory: TERM-SCROLL-006
  final void Function(int ticks)? onScrollSendTicks;

  /// 各方向是否存在 pane 的映射（用于视觉反馈）
  final Map<SwipeDirection, bool>? navigableDirections;

  /// 点击终端区域时的回调
  final VoidCallback? onTap;

  /// 点击 OSC 8 链接时的回调（传给启动协调器，#12）。
  ///
  /// 由行组件的 recognizer / 探针（Phase 5 #14、#15）调用。
  /// 为 null 时点击链接无反应。
  final void Function(String url)? onLinkTap;

  const AnsiTextView({
    super.key,
    required this.text,
    required this.paneWidth,
    required this.paneHeight,
    this.onKeyInput,
    this.backgroundColor = const Color(0xFF1E1E1E),
    this.foregroundColor = const Color(0xFFD4D4D4),
    this.mode = TerminalMode.normal,
    this.zoomEnabled = true,
    this.onZoomChanged,
    this.verticalScrollController,
    this.cursorX = 0,
    this.cursorY = 0,
    this.caret,
    this.herdrHyperlinks,
    this.scrollbackLinkCache,
    this.currentScrollbackSnapshotIdentity,
    this.onArrowSwipe,
    this.onTwoFingerSwipe,
    this.navigableDirections,
    this.onTap,
    this.onLinkTap,
    this.onScrollSendTicks,
  });

  @override
  ConsumerState<AnsiTextView> createState() => AnsiTextViewState();
}

/// AnsiTextView 的门面 State（P3-2 组合根）。
///
/// 以 has-a 方式持有显示模型、按键引擎、手势引擎、滚动驱动，
/// 只负责公开 API 的委托和到 [AnsiTerminalView] 的接线。
/// 协作对象全部在 initState 中创建（`late final`）。
/// 即使测试直接 new `AnsiTextViewState()`，静态委托
/// （[deriveBaseChar]/[isAsciiPrintable]）也不触碰实例状态。
class AnsiTextViewState extends ConsumerState<AnsiTextView>
    implements AnsiGestureHost, AnsiScrollDriverHost {
  final FocusNode _focusNode = FocusNode();
  final ScrollController _horizontalScrollController = ScrollController();

  /// 光标闪烁用（离散开关）。若用连续动画，每个 vsync 都会重绘，
  /// 空闲时也会占用 60-120fps，因此改为每 500ms 切换一次 ON/OFF。
  late final CaretBlinkController _caretVisible;

  /// 显示模型（持有 parser、缓存、行高）。
  late final AnsiDisplayModel _content;

  /// 按键事件状态机（持有 4 个修饰键状态）。
  late final AnsiKeyInputEngine _keyEngine;

  /// 触摸操作状态机（持有缩放、滑动、tick）。
  late final AnsiGestureEngine _gestureEngine;

  /// 垂直滚动的持有与控制指令。
  late final AnsiScrollDriver _scrollDriver;

  /// 选择模式的链接点击解析注册表（Phase 5 #15、gamma 设计）。
  ///
  /// 创建与持有在本 State，登记 / 注销由行组件（AnsiLineRow 的
  /// State）负责。解析由 AnsiTerminalView 内的探针（registry 直连
  /// 方式）完成。不接线 `onLinkProbeTap` 合成方式（防止重复启动，
  /// 禁止同时接线）。
  final AnsiLinkProbeRegistry _linkProbeRegistry = AnsiLinkProbeRegistry();

  /// 长按选字的命中测试注册表（行 State 自行登记）。
  final AnsiTextProbeRegistry _textProbeRegistry = AnsiTextProbeRegistry();

  /// 承载列表与操作条的 Stack（手柄坐标换算用）。
  final GlobalKey _viewStackKey = GlobalKey();

  /// 进行中 / 已完成的文本选择（null = 无选区）。
  TerminalTextSelection? _selection;

  /// 选区存在期间冻结的源文本（选字时内容不再跟随轮询更新）。
  ///
  /// 冻结在文本层而不是解析结果层：解析器的行缓存与文本一一对应，直接复用
  /// 旧的解析行会命中解析器的断言。
  String? _selectionSourceText;

  /// 最近一次 build 使用的源文本（进入选字时作为冻结快照）。
  String? _lastText;

  /// 选区存在期间冻结的纯文本行（复制时从这里截取）。
  List<String>? _selectionText;

  /// 手指尚未松开（拖动中）。
  bool _selectionDragging = false;

  /// 正在拖动的端点（null = 没有拖动；true = anchor，false = focus）。
  bool? _draggingAnchor;

  /// 最近一次拖动的 global 位置（自动滚动时用它扩展选区）。
  Offset? _lastDragGlobal;

  /// 拖到视口上下边缘时的自动滚动。
  Timer? _autoScrollTimer;
  int _autoScrollDirection = 0;

  /// 手柄拖动开始时，抓取点相对端点所在行行中心的纵向偏移。
  ///
  /// 圆钮在行外（小字号时命中区中心也在行外），直接按手指坐标解析会让端点
  /// 跳到相邻行；解析时扣掉这个偏移，等价于始终按"行中心"解析。
  double _handleGrabDy = 0;

  /// 上一次 build 的字号 / 视口 / 缩放（变化后手柄位置要重算）。
  ({double fontSize, double width, double height, double scale})?
  _lastHandleGeometry;

  /// 选字起点已确定、等待下一帧解析的按下位置。
  ///
  /// 光标可见时光标行的段落里多一个零宽占位符，此时解析会让起点偏移错一位。
  /// 所以先触发一次重建（选字期间不画光标），下一帧再用同一坐标解析。
  Offset? _pendingSelectionStart;

  /// 进入选字时视图是否贴在底部（退出后需要重新追底）。
  bool _selectionWasAtBottom = false;

  /// herdr 普通显示链接叠加的 memo
  /// （输入相同时返回上次的结果）。
  final HerdrHyperlinkReconcileMemo _herdrHyperlinkMemo =
      HerdrHyperlinkReconcileMemo();

  /// herdr 滚动模式链接叠加的 memo。
  /// 以 `(cache.generation, cache.revision)` 为键
  /// （参见 [ScrollbackLinkCache.revision] 的文档）。
  final HerdrScrollbackHyperlinkMemo _scrollbackHyperlinkMemo =
      HerdrScrollbackHyperlinkMemo();

  /// 最近一次 `build()` 计算出的正文（应用 herdr 链接叠加
  /// **之前**的已解析行）。只有 [bodyLineTexts] 被调用时才
  /// 转换为纯文本的惰性求值（功耗策略 #128。设置关闭、tmux
  /// backend 等没人调用 `bodyLineTexts()` 的情况下，不付出 `segments.map((s)=>s.text).join()` 的开销）。
  /// 绘制前（`initState` 刚结束时）为 `null`。
  List<ParsedLine>? _bodyLineTextsSource;

  /// [bodyLineTexts] 计算结果的 memo（只要 [_bodyLineTextsSource]
  /// 因 `AnsiDisplayModel.parsedLines` 的缓存而保持同一实例，
  /// 每次调用就不重新计算）。
  List<ParsedLine>? _cachedBodyLineTextsSource;
  List<String>? _cachedBodyLineTexts;

  /// 用于绘制的已解析光标位置与是否可绘制。
  ({int x, int y, bool draw}) get _resolvedCaret =>
      AnsiDisplayModel.resolveCaret(
        caret: widget.caret,
        cursorX: widget.cursorX,
        cursorY: widget.cursorY,
      );

  @override
  void initState() {
    super.initState();
    _caretVisible = CaretBlinkController();
    // 协作对象在 initState / late final 中创建（不要写成字段
    // 初始化器）。这是为了避免直接 new `AnsiTextViewState()` 的测试
    // 抛出 LateInitializationError 的约定（v2、critique §2.3）。
    _content = AnsiDisplayModel(
      foreground: widget.foregroundColor,
      background: widget.backgroundColor,
    );
    _gestureEngine = AnsiGestureEngine(host: this);
    _keyEngine = AnsiKeyInputEngine();
    _scrollDriver = AnsiScrollDriver(content: _content, host: this);

    // 外部未传入 ScrollController 时在内部创建
    _scrollDriver.attach();
    _scrollDriver.controller.addListener(_onScrollDuringSelection);
  }

  /// 选区存在时列表滚动后重算手柄位置（等这一帧布局完再重建）。
  void _onScrollDuringSelection() {
    if (_selection == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selection != null) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _caretVisible.setVisible(TickerMode.valuesOf(context).enabled);
  }

  @override
  void didUpdateWidget(AnsiTextView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.foregroundColor != widget.foregroundColor ||
        oldWidget.backgroundColor != widget.backgroundColor) {
      // 仅在颜色变化时重建 AnsiParser 并使缓存失效
      // （等价于现有的重建 parser → _invalidateCache）。
      _content.updatePalette(
        foreground: widget.foregroundColor,
        background: widget.backgroundColor,
      );
    }
    if (oldWidget.mode != widget.mode) {
      _gestureEngine.cancelLongPress();
      _clearSelection();
    }
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _gestureEngine.dispose();
    _caretVisible.dispose();
    _focusNode.dispose();
    _horizontalScrollController.dispose();
    _scrollDriver.controller.removeListener(_onScrollDuringSelection);
    // 仅在内部创建时销毁
    _scrollDriver.dispose();
    super.dispose();
  }

  // === 公开 API（委托） ===

  /// 重置缩放
  void resetZoom() => _gestureEngine.resetZoom();

  /// 获取当前缩放比例
  double get currentScale => _gestureEngine.currentScale;

  /// 立即滚动，使指定行索引位于视口最顶部。
  void jumpToLineFromTop(int lineIndex, [int attempt = 0]) =>
      _scrollDriver.jumpToLineFromTop(lineIndex, attempt);

  /// 滚动到最底部
  Future<void> scrollToBottom() => _scrollDriver.scrollToBottom();

  /// 跟随内容跳到最底部（自动滚动，Issue #87）。
  void followToBottom([int attempt = 0]) =>
      _scrollDriver.followToBottom(attempt);

  /// 滚动到最顶部
  void scrollToTop() => _scrollDriver.scrollToTop();

  /// 滚动到光标位置
  void scrollToCaret() => _scrollDriver.scrollToCaret();

  /// 当前正在绘制的行范围（`AnsiScrollDriver.visibleLineRange` 的
  /// 委托）。
  ({int top, int bottom})? visibleLineRange() =>
      _scrollDriver.visibleLineRange();

  /// 最近一次 `build()` 计算出的正文纯文本行
  /// （参见 [_bodyLineTextsSource]）。与应用 herdr 链接叠加之前的
  /// 行数、行内容一致（叠加层只改变显示样式，行数、
  /// 文本内容本身不变）。只有被调用时才转换的惰性求值
  /// （功耗策略 #128）。不 throw、sync、副作用只有
  /// 更新这个 memo。绘制前（`initState` 刚结束时）为空列表。
  List<String> bodyLineTexts() {
    final source = _bodyLineTextsSource;
    if (source == null) return const [];
    if (identical(_cachedBodyLineTextsSource, source)) {
      return _cachedBodyLineTexts!;
    }
    final texts = List<String>.generate(
      source.length,
      (i) => source[i].segments.map((s) => s.text).join(),
      growable: false,
    );
    _cachedBodyLineTextsSource = source;
    _cachedBodyLineTexts = texts;
    return texts;
  }

  // === 修饰键开关（供外部控制） ===

  void toggleCtrl() {
    setState(() => _keyEngine.toggleCtrl());
    HapticFeedback.selectionClick();
  }

  void toggleAlt() {
    setState(() => _keyEngine.toggleAlt());
    HapticFeedback.selectionClick();
  }

  void toggleShift() {
    setState(() => _keyEngine.toggleShift());
    HapticFeedback.selectionClick();
  }

  bool get ctrlPressed => _keyEngine.ctrlPressed;
  bool get altPressed => _keyEngine.altPressed;
  bool get shiftPressed => _keyEngine.shiftPressed;

  void resetModifiers() {
    setState(_keyEngine.resetModifiers);
  }

  /// 是否为单个 ASCII 可打印字符 (0x20-0x7E)
  ///
  /// 为了让测试能直接引用而公开（@visibleForTesting）。
  @visibleForTesting
  static bool isAsciiPrintable(String s) => AnsiKeyComposer.isAsciiPrintable(s);

  /// event.character 为非 ASCII（OS 合成字符）时，从 logicalKey
  /// 推导 ASCII 字符（静态委托，不使用实例状态）。
  ///
  /// 为了让测试能直接引用而公开（@visibleForTesting）。
  @visibleForTesting
  String? deriveBaseChar(String keyLabel, {bool shiftPressed = false}) =>
      AnsiKeyComposer.deriveBaseChar(keyLabel, shiftPressed: shiftPressed);

  // === 按键事件（经引擎、实时引用） ===

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) =>
      _keyEngine.handleKeyEvent(node, event, onKeyInput: widget.onKeyInput);

  // === AnsiGestureHost 实现 ===

  @override
  TerminalMode get mode => widget.mode;

  @override
  bool get zoomEnabled => widget.zoomEnabled;

  @override
  Map<SwipeDirection, bool>? get navigableDirections =>
      widget.navigableDirections;

  @override
  void Function(SwipeDirection direction)? get onTwoFingerSwipe =>
      widget.onTwoFingerSwipe;

  @override
  void Function(String direction)? get onArrowSwipe => widget.onArrowSwipe;

  @override
  void Function(int ticks)? get onScrollSendTicks => widget.onScrollSendTicks;

  @override
  void Function(Offset globalPosition)? get onSelectionStart =>
      _onSelectionStart;

  @override
  void Function(Offset globalPosition)? get onSelectionUpdate =>
      _onSelectionUpdate;

  @override
  VoidCallback? get onSelectionEnd => _onSelectionEnd;

  /// 选字开始：冻结当前内容 → 以命中点为起止建立选区。
  void _onSelectionStart(Offset globalPosition) {
    if (!mounted) return;
    final sourceText = _lastText;
    if (sourceText == null) return;
    _selectionSourceText = sourceText;
    _selectionText = List<String>.unmodifiable(bodyLineTexts());
    _selectionDragging = true;
    if (_selection != null) {
      // 重新选字：光标早已隐藏，可以直接解析。追底状态沿用上一次进入时的记录。
      final point = _textProbeRegistry.resolve(globalPosition);
      if (point != null) {
        _selection = TerminalTextSelection(anchor: point, focus: point);
      }
      setState(() {});
      return;
    }
    if (_pendingSelectionStart == null) _selectionWasAtBottom = _isAtBottom();
    _pendingSelectionStart = globalPosition;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final start = _pendingSelectionStart;
      if (start == null) return;
      _pendingSelectionStart = null;
      if (!mounted || _selection != null) return;
      final point = _textProbeRegistry.resolve(start);
      if (point == null) return;
      _selection = TerminalTextSelection(anchor: point, focus: point);
      setState(() {});
    });
  }

  /// 选字拖动：更新焦点端点。
  void _onSelectionUpdate(Offset globalPosition) {
    if (!mounted || _selection == null) return;
    _draggingAnchor = false;
    _applyDraggedPoint(globalPosition);
  }

  /// 拖动选区端点手柄（isStart = 起点手柄）。
  /// 按下手柄（尚未移动）：从现在起忽略外层长按，否则按住手柄不动会开始
  /// 新的选字，把原选区丢掉。
  void _onHandleGrab() => _gestureEngine.setLongPressSuppressed(true);

  /// 指针离开手柄（抬起或被系统取消）：解除长按抑制。
  void _onHandleRelease() => _gestureEngine.setLongPressSuppressed(false);

  /// 拖动手柄（isAnchor = 这个手柄对应 anchor 端还是 focus 端，拖动期间不变）。
  void _onHandleDrag(bool isAnchor, Offset globalPosition) {
    final current = _selection;
    if (!mounted || current == null) return;
    if (_draggingAnchor == null) {
      final rowTop = _textProbeRegistry
          .globalPositionFor(isAnchor ? current.anchor : current.focus)
          ?.dy;
      _handleGrabDy = rowTop == null
          ? 0.0
          : globalPosition.dy - (rowTop + _content.lineHeight / 2);
    }
    _draggingAnchor = isAnchor;
    _selectionDragging = true;
    _applyDraggedPoint(globalPosition - Offset(0, _handleGrabDy));
  }

  /// 手柄拖动结束：停止自动滚动，重新显示操作条。
  void _onHandleDragEnd() {
    _stopAutoScroll();
    _handleGrabDy = 0;
    _draggingAnchor = null;
    if (!mounted || _selection == null) return;
    if (_selection!.isCollapsed) {
      // 两端拖到重合：没有选中任何字符，直接退出。
      _clearSelection();
      return;
    }
    _selectionDragging = false;
    setState(() {});
  }

  /// 把正在拖动的端点移到 [globalPosition]，并按位置更新自动滚动。
  void _applyDraggedPoint(Offset globalPosition) {
    final current = _selection;
    if (!mounted || current == null) return;
    final point = _textProbeRegistry.resolve(globalPosition);
    _lastDragGlobal = globalPosition;
    if (point != null) {
      final next = _draggingAnchor ?? false
          ? TerminalTextSelection(anchor: point, focus: current.focus)
          : TerminalTextSelection(anchor: current.anchor, focus: point);
      if (next.anchor != current.anchor || next.focus != current.focus) {
        _selection = next;
      }
    }
    setState(() {});
    _updateAutoScroll(globalPosition);
  }

  /// 拖动位置进入视口上下边缘区域时开始自动滚动（每 60ms 两行），离开则停。
  void _updateAutoScroll(Offset globalPosition) {
    final rect = _viewportRect();
    if (rect == null || _selection == null) {
      _stopAutoScroll();
      return;
    }
    const edge = 28.0;
    var direction = 0;
    if (globalPosition.dy < rect.top + edge) {
      direction = -1;
    } else if (globalPosition.dy > rect.bottom - edge) {
      direction = 1;
    }
    if (direction == 0) {
      _stopAutoScroll();
      return;
    }
    _autoScrollDirection = direction;
    _autoScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 60),
      (_) => _autoScrollTick(),
    );
  }

  void _autoScrollTick() {
    final controller = _scrollDriver.controller;
    if (!mounted || _selection == null || !controller.hasClients) {
      _stopAutoScroll();
      return;
    }
    final position = controller.position;
    final target =
        (position.pixels + _autoScrollDirection * _content.lineHeight * 2)
            .clamp(0.0, position.maxScrollExtent);
    if (target == position.pixels) return;
    controller.jumpTo(target);
    final last = _lastDragGlobal;
    if (last != null) _applyDraggedPoint(last);
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollDirection = 0;
  }

  /// 终端列表视口在屏幕上的矩形（判断拖动位置是否贴近上下边缘）。
  Rect? _viewportRect() {
    final controller = _scrollDriver.controller;
    if (!controller.hasClients) return null;
    final renderObject = controller.position.context.notificationContext
        ?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.attached) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  /// 选字松手：停止拖动，显示操作条。
  void _onSelectionEnd() {
    if (!mounted) return;
    _stopAutoScroll();
    _draggingAnchor = null;
    if (_selection == null || _selection!.isCollapsed) {
      // 只长按不动就松手：没有选中任何字符，直接退出（否则内容会一直冻结、
      // 光标不显示，直到用户再点一下）。
      _clearSelection();
      return;
    }
    _selectionDragging = false;
    setState(() {});
  }

  /// 清除选区并解除内容冻结（之前贴底的话重新追底）。
  void _clearSelection() {
    if (_selection == null && _pendingSelectionStart == null) return;
    _stopAutoScroll();
    _gestureEngine.setLongPressSuppressed(false);
    _handleGrabDy = 0;
    _draggingAnchor = null;
    _lastDragGlobal = null;
    _pendingSelectionStart = null;
    _selection = null;
    _selectionSourceText = null;
    _selectionText = null;
    _selectionDragging = false;
    final follow = _selectionWasAtBottom;
    _selectionWasAtBottom = false;
    if (mounted) setState(() {});
    if (follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollDriver.followToBottom();
      });
    }
  }

  /// 选区端点手柄（画在列表上层，拖动可调整选区）。
  ///
  /// 长按拖动途中不显示（手指本身就是端点）；松手后与手柄拖动中显示。
  List<Widget> _buildSelectionHandles() {
    final selection = _selection;
    if (selection == null) return const <Widget>[];
    // 长按拖动途中不显示（手指本身就是端点）；手柄拖动中始终显示，即使两端
    // 暂时重合（否则正在拖的手柄会消失，拖动手势跟着断掉）。
    if (_selectionDragging && _draggingAnchor == null) return const <Widget>[];
    if (selection.isCollapsed && _draggingAnchor == null) {
      return const <Widget>[];
    }
    final stack = _viewStackKey.currentContext?.findRenderObject();
    if (stack is! RenderBox || !stack.attached) return const <Widget>[];
    final handles = <Widget>[];
    // 手柄按端点身份（anchor / focus）建，拖动中两端交叉也不会换手；
    // 圆钮朝上还是朝下只看该端点此刻是不是起点。
    for (final (isAnchor: isAnchor, point: point) in [
      (isAnchor: true, point: selection.anchor),
      (isAnchor: false, point: selection.focus),
    ]) {
      final global = _textProbeRegistry.globalPositionFor(point);
      if (global == null) continue;
      final local = stack.globalToLocal(global);
      final isStart = isAnchor
          ? selection.anchor < selection.focus
          : selection.focus < selection.anchor;
      handles.add(
        _SelectionHandle(
          key: ValueKey(
            isAnchor ? 'selection-handle-anchor' : 'selection-handle-focus',
          ),
          isStart: isStart,
          lineHeight: _content.lineHeight,
          left: local.dx,
          top: local.dy,
          onGrab: _onHandleGrab,
          onDrag: (position) => _onHandleDrag(isAnchor, position),
          onDragEnd: _onHandleDragEnd,
          onRelease: _onHandleRelease,
        ),
      );
    }
    return handles;
  }

  /// 复制选中的文本到剪贴板。
  Future<void> _copySelection() async {
    final selection = _selection;
    final lines = _selectionText;
    if (selection == null || lines == null) return;
    final text = selection.text(lines);
    _clearSelection();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.termSelectionCopied)));
  }

  bool _isAtBottom() {
    final controller = _scrollDriver.controller;
    if (!controller.hasClients) return true;
    final position = controller.position;
    return position.pixels >= position.maxScrollExtent - 1.0;
  }

  /// 选字完成后的操作条（复制 / 取消）；拖动中与空选区不显示。
  Widget? _buildSelectionBar(BuildContext context) {
    final selection = _selection;
    if (selection == null || _selectionDragging || selection.isCollapsed) {
      return null;
    }
    final materialL10n = MaterialLocalizations.of(context);
    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(20),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              onPressed: _copySelection,
              icon: const Icon(Icons.copy, size: 18),
              label: Text(materialL10n.copyButtonLabel),
            ),
            TextButton(
              onPressed: _clearSelection,
              child: Text(materialL10n.cancelButtonLabel),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void Function(double scale)? get onZoomChanged => widget.onZoomChanged;

  @override
  double get lineHeight => _content.lineHeight;

  @override
  bool get isMounted => mounted;

  @override
  void notifyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void commitZoom(double scale) {
    final settings = ref.read(settingsProvider);
    final committed = clampZoomFactor(settings.zoomFactor * scale);
    ref.read(settingsProvider.notifier).setZoomFactor(committed);
    widget.onZoomChanged?.call(1.0);
    if (mounted) setState(() {});
  }

  // === AnsiScrollDriverHost 实现 ===

  @override
  ScrollController? get externalVerticalScrollController =>
      widget.verticalScrollController;

  @override
  int get paneHeight => widget.paneHeight;

  @override
  ({int x, int y, bool draw}) get resolvedCaret => _resolvedCaret;

  @override
  bool get isActive => mounted;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    // select 专用（4 条路径分离、D12）: 文本选择只在选择模式下。
    // scrollSend 不包含在内（不放置 SelectionArea）。
    final isSelectMode = widget.mode == TerminalMode.select;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 把屏幕尺寸通知给 TerminalDisplayProvider（用于调整大小对话框）
        // build 过程中禁止修改 provider，因此放到帧之后执行
        // 仅在值变化时更新（防止无限循环）
        final currentDisplay = ref.read(terminalDisplayProvider);
        if (currentDisplay.screenWidth != constraints.maxWidth ||
            currentDisplay.screenHeight != constraints.maxHeight) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              ref
                  .read(terminalDisplayProvider.notifier)
                  .updateScreenSize(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  );
            }
          });
        }

        // 确定基础字体大小
        late final double baseFontSize;
        if (settings.isAutoFit) {
          // 自动适配: 按屏幕宽度计算
          final calcResult = FontCalculator.calculate(
            screenWidth: constraints.maxWidth,
            paneCharWidth: widget.paneWidth,
            fontFamily: settings.fontFamily,
            minFontSize: settings.minFontSize,
          );
          baseFontSize = calcResult.fontSize;
        } else {
          // 手动设置: 使用 settings.fontSize
          baseFontSize = settings.fontSize;
        }

        // 应用双指缩放倍率（持久 zoomFactor × 基础大小，并做钳制）
        final fontSize = zoomedFontSize(
          baseFontSize: baseFontSize,
          zoomFactor: settings.zoomFactor,
          minFontSize: settings.minFontSize,
        );

        // 字号 / 视口变化后手柄位置要重算：几何在这一帧布局后才更新，帧后
        // 再重建一次。
        final handleGeometry = (
          fontSize: fontSize,
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          scale: _gestureEngine.currentScale,
        );
        if (_selection != null &&
            _lastHandleGeometry != null &&
            handleGeometry != _lastHandleGeometry) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _selection != null) setState(() {});
          });
        }
        _lastHandleGeometry = handleGeometry;

        // 计算终端宽度（以缩放后的实际大小为基准）
        final terminalWidth = FontCalculator.calculateTerminalWidth(
          paneCharWidth: widget.paneWidth,
          fontSize: fontSize,
          fontFamily: settings.fontFamily,
        );

        // 宽度超出屏幕时启用水平滚动（缩放时溢出部分可以平移）
        final needsHorizontalScroll = terminalWidth > constraints.maxWidth;

        // 获取行数据（使用缓存，用于虚拟滚动）
        // 选区存在期间使用冻结的源文本，保证选中坐标不随轮询漂移。
        final sourceText = _selectionSourceText ?? widget.text;
        _lastText = sourceText;
        final parsedLines = _content.parsedLines(
          text: sourceText,
          fontSize: fontSize,
          fontFamily: settings.fontFamily,
        );

        // 只持有应用 herdr 链接叠加**之前**的正文（parsedLines）
        // 的引用（功耗策略 #128）。转换为纯
        // 文本（`segments.map((s)=>s.text).join()`，
        // 与 `herdr_hyperlink_reconciler.dart` 同一表达式）只在 [bodyLineTexts]
        // 真正被调用时才做（惰性求值）。
        _bodyLineTextsSource = parsedLines;

        // herdr 普通显示的链接叠加。
        // 滚动模式（select）不叠加普通显示的 viewport 链接，
        // 而是切换为经由 ScrollbackLinkCache 的叠加。
        final displayLines = isSelectMode
            ? _scrollbackHyperlinkMemo.overlay(
                bodyLines: parsedLines,
                parser: _content.parser,
                cache: widget.scrollbackLinkCache,
                currentSnapshotIdentity:
                    widget.currentScrollbackSnapshotIdentity,
              )
            : _herdrHyperlinkMemo.reconcile(
                bodyLines: parsedLines,
                parser: _content.parser,
                hyperlinks: widget.herdrHyperlinks,
                paneWidth: widget.paneWidth,
                paneHeight: widget.paneHeight,
              );

        // 与行无关的基础样式只计算一次
        // （避免在 itemBuilder 内每帧调用 GoogleFonts）
        final baseTextStyle = TerminalFontStyles.getTextStyle(
          settings.fontFamily,
          fontSize: fontSize,
          height: FontCalculator.lineHeightRatio,
          color: widget.foregroundColor,
        );

        final lineHeight = _content.lineHeight;

        // 内容不足视口高度时，用顶部内边距把内容对齐到底部
        // （即使历史很少的实时显示，看起来也像自然的终端）。
        // 内容高度 ≥ 视口高度时不加内边距（保持原有行为）。
        final contentHeight = displayLines.length * lineHeight;
        final viewportHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : contentHeight;
        final bottomAlignPadding = contentHeight < viewportHeight
            ? viewportHeight - contentHeight
            : 0.0;

        // 选区存在期间不画光标：光标行的段落多一个零宽占位符，会让命中与
        // 高亮的字符偏移错一位；不画光标后所有行的偏移都与纯文本一致。
        final resolvedCaret =
            _selection != null || _pendingSelectionStart != null
            ? (x: 0, y: 0, draw: false)
            : _resolvedCaret;

        return AnsiTerminalView(
          verticalController: _scrollDriver.controller,
          padding: EdgeInsets.only(top: bottomAlignPadding),
          physics: widget.mode == TerminalMode.scrollSend
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
          itemCount: displayLines.length,
          itemExtent: lineHeight,
          rowBuilder: (context, index) => AnsiLineRow(
            line: displayLines[index],
            index: index,
            selectionRange: _selection?.rangeForLine(
              index,
              lineLength: displayLines[index].segments.fold<int>(
                0,
                (sum, segment) => sum + segment.text.length,
              ),
            ),
            textProbeRegistry: _textProbeRegistry,
            content: _content,
            parsedLineCount: displayLines.length,
            paneHeight: widget.paneHeight,
            mode: widget.mode,
            showTerminalCursor: settings.showTerminalCursor,
            resolvedCaret: resolvedCaret,
            caretVisible: _caretVisible,
            baseTextStyle: baseTextStyle,
            fontSize: fontSize,
            fontFamily: settings.fontFamily,
            terminalWidth: terminalWidth,
            lineHeight: lineHeight,
            needsHorizontalScroll: needsHorizontalScroll,
            onLinkTap: widget.onLinkTap,
            probeRegistry: _linkProbeRegistry,
          ),
          needsHorizontalScroll: needsHorizontalScroll,
          terminalWidth: terminalWidth,
          viewportHeight: constraints.maxHeight,
          horizontalController: _horizontalScrollController,
          mode: widget.mode,
          isSelectMode: isSelectMode,
          zoomEnabled: widget.zoomEnabled,
          backgroundColor: widget.backgroundColor,
          currentScale: _gestureEngine.currentScale,
          focusNode: _focusNode,
          onKeyEvent: _handleKeyEvent,
          onTap: () {
            if (_selection != null || _pendingSelectionStart != null) {
              _clearSelection();
            }
            widget.onTap?.call();
          },
          onSelectionCancel: _clearSelection,
          onLongPressCancel: _gestureEngine.cancelLongPress,
          selectionBar: _buildSelectionBar(context),
          selectionHandles: _buildSelectionHandles(),
          viewStackKey: _viewStackKey,
          onLongPressStart: _gestureEngine.onLongPressStart,
          onLongPressMoveUpdate: _gestureEngine.onLongPressMoveUpdate,
          onLongPressEnd: _gestureEngine.onLongPressEnd,
          onScaleStart: _gestureEngine.onScaleStart,
          onScaleUpdate: _gestureEngine.onScaleUpdate,
          onScaleEnd: _gestureEngine.onScaleEnd,
          onScrollSendDragStart: _gestureEngine.onScrollSendDragStart,
          onScrollSendDragUpdate: _gestureEngine.onScrollSendDragUpdate,
          onScrollSendDragEnd: _gestureEngine.onScrollSendDragEnd,
          onPointerDown: _gestureEngine.pointerDown,
          onPointerUp: _gestureEngine.pointerUp,
          onPointerCancel: _gestureEngine.pointerCancel,
          isLongPressing:
              _gestureEngine.isLongPressing && !_gestureEngine.isSelecting,
          lastSwipeDirection: _gestureEngine.lastSwipeDirection,
          isTwoFingerPanning: _gestureEngine.isTwoFingerPanning,
          twoFingerSwipeResult: _gestureEngine.twoFingerSwipeResult,
          twoFingerPanDelta: _gestureEngine.twoFingerPanDelta,
          navigableDirections: widget.navigableDirections,
          // 选择模式的链接点击（registry 直连方式，不接线合成目标 onLinkProbeTap
          // ＝防止重复启动）。resolveUrl 之后的委托目标是 onLinkTap。
          probeRegistry: _linkProbeRegistry,
          onLinkTap: widget.onLinkTap,
        );
      },
    );
  }
}

/// 选区端点手柄：拖动可调整选区。
///
/// 命中区宽 44px，比外观大；起点手柄的圆钮在行上方，终点手柄的圆钮在行下方。
class _SelectionHandle extends StatefulWidget {
  const _SelectionHandle({
    super.key,
    required this.isStart,
    required this.lineHeight,
    required this.left,
    required this.top,
    required this.onGrab,
    required this.onDrag,
    required this.onDragEnd,
    required this.onRelease,
  });

  final bool isStart;
  final double lineHeight;
  final double left;
  final double top;

  /// 手指按在手柄上（尚未移动）。
  final VoidCallback onGrab;

  /// 拖动开始 / 移动（global 位置）。
  final void Function(Offset globalPosition) onDrag;

  /// 拖动结束（手指抬起，或拖动被取消）。
  final VoidCallback onDragEnd;

  /// 指针离开手柄（抬起或被系统取消）。
  final VoidCallback onRelease;

  static const double _hitWidth = 44.0;
  static const double _knob = 12.0;

  @override
  State<_SelectionHandle> createState() => _SelectionHandleState();
}

class _SelectionHandleState extends State<_SelectionHandle> {
  bool _dragging = false;

  void _endDrag() {
    if (!_dragging) return;
    _dragging = false;
    widget.onDragEnd();
  }

  /// 指针真正离开手柄时才解除长按抑制。
  ///
  /// 外层长按在 500ms 赢下竞技场时，手柄的拖动识别器会先收到 onPanCancel、
  /// 之后外层才回调 onLongPressStart；如果在 onPanCancel 里就解除抑制，按住
  /// 手柄不动会开始新的选字，把原选区丢掉。
  void _release() {
    _endDrag();
    widget.onRelease();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: widget.left - _SelectionHandle._hitWidth / 2,
      top: widget.isStart ? widget.top - _SelectionHandle._knob : widget.top,
      width: _SelectionHandle._hitWidth,
      height: widget.lineHeight + _SelectionHandle._knob,
      child: Listener(
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 吞掉点击，避免触发外层的"轻点清除选区"。
          onTap: () {},
          onPanDown: (_) => widget.onGrab(),
          onPanStart: (details) {
            _dragging = true;
            widget.onDrag(details.globalPosition);
          },
          onPanUpdate: (details) => widget.onDrag(details.globalPosition),
          onPanEnd: (_) => _endDrag(),
          onPanCancel: _endDrag,
          child: Align(
            alignment: widget.isStart
                ? Alignment.topCenter
                : Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isStart) _knobWidget(),
                Container(
                  width: 2,
                  height: widget.lineHeight,
                  color: DesignColors.primary,
                ),
                if (!widget.isStart) _knobWidget(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _knobWidget() => Container(
    width: _SelectionHandle._knob,
    height: _SelectionHandle._knob,
    decoration: const BoxDecoration(
      color: DesignColors.primary,
      shape: BoxShape.circle,
    ),
  );
}
