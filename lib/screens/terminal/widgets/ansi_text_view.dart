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

/// ANSIテキスト表示ウィジェット
///
/// capture-pane -e の出力をANSIカラー付きで表示する。
/// RichText/SelectableTextを使用し、xterm依存を排除。
class AnsiTextView extends ConsumerStatefulWidget {
  /// 表示するANSIテキスト
  final String text;

  /// ペインの文字幅
  final int paneWidth;

  /// ペインの文字高さ
  final int paneHeight;

  /// キー入力コールバック
  final void Function(KeyInputEvent)? onKeyInput;

  /// 背景色
  final Color backgroundColor;

  /// 前景色
  final Color foregroundColor;

  /// 操作モード
  final TerminalMode mode;

  /// ピンチズームが有効かどうか
  final bool zoomEnabled;

  /// ズームスケール変更時のコールバック
  final void Function(double scale)? onZoomChanged;

  /// 外部から渡される垂直スクロールコントローラー（オプション）
  final ScrollController? verticalScrollController;

  /// カーソルX位置（0-based）
  final int cursorX;

  /// カーソルY位置（0-based, ペイン上部基準）
  final int cursorY;

  /// herdr のカーソル情報（Phase 4）。
  ///
  /// null なら従来どおり [cursorX] / [cursorY]（tmux 等）を描画する。
  /// 非 null の場合、[PaneCaret.visible] == false・位置不明（x/y null）・
  /// 範囲外（frame 寸法を超える）は**カーソルを描画しない**（従来の
  /// cursorX/cursorY へフォールバックしない。`cursor: null` 観測と正当な
  /// `(0,0)` を nullable で分離するため）。座標変換（[FontCalculator]
  /// による全角セル・行末のオフセット計算）は [cursorX] / [cursorY] と
  /// 同じ経路へ集約する。
  final PaneCaret? caret;

  /// herdr 通常表示のリンク情報。
  ///
  /// null なら重ね合わせを行わない（パーサ由来の OSC 8 のみ表示。既存挙動と
  /// 同一）。[mode] が [TerminalMode.select]（スクロールモード）の間は、
  /// このフィールドの値に関わらず重ね合わせを行わない（スクロールモード中は
  /// 通常表示の viewport リンクを重ねず、別経路の `ScrollbackLinkCache` に
  /// 切り替える）。
  final PaneHyperlinks? herdrHyperlinks;

  /// herdr スクロールモードのリンクキャッシュ。
  ///
  /// [mode] が [TerminalMode.select] のときだけ参照する。`null` なら
  /// 重ね合わせを行わない（未取得・機能 OFF・非 herdr backend 等）。
  /// 世代ガード（[currentScrollbackSnapshotIdentity] との identity・
  /// generation 照合。identity は `==` で比較する）は [AnsiTextViewState]
  /// 側で行う（`herdr_scrollback_hyperlink_overlay.dart`）。
  final ScrollbackLinkCache? scrollbackLinkCache;

  /// 現在のスクロールモードのスナップショット identity。
  ///
  /// `TerminalScrollFollowController.currentSnapshotIdentity` と同じ形。
  /// [scrollbackLinkCache] の identity・generation のどちらかと一致しなければ
  /// 重ね合わせない（スナップショット差し替え後の結果を表示に混ぜない）。
  final ({Object? identity, int generation})? currentScrollbackSnapshotIdentity;

  /// ホールド+スワイプで矢印キー入力時のコールバック
  /// direction: 'Up', 'Down', 'Left', 'Right'
  final void Function(String direction)? onArrowSwipe;

  /// 2本指スワイプでペイン切り替え時のコールバック
  final void Function(SwipeDirection direction)? onTwoFingerSwipe;

  /// scrollSend モード中のドラッグ累積ティック通知コールバック（M2・D5）。
  ///
  /// `ticks > 0` = 上スクロール送信・`ticks < 0` = 下スクロール送信。
  /// 1 ティック = 行高 × 1.5（`_lineHeight` 基準・±25% ヒステリシス）。
  /// null なら通知しない。
  // inventory: TERM-SCROLL-006
  final void Function(int ticks)? onScrollSendTicks;

  /// 各方向にペインが存在するかのマップ（視覚フィードバック用）
  final Map<SwipeDirection, bool>? navigableDirections;

  /// ターミナル領域タップ時のコールバック
  final VoidCallback? onTap;

  /// OSC 8 リンクタップ時のコールバック（起動コーディネータへ伝搬・#12）。
  ///
  /// 行ウィジェットの recognizer / プローブ（Phase 5 #14・#15）が呼び出す。
  /// null の場合はリンクタップは無反応。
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

/// AnsiTextView のファサード State（P3-2 合成ルート）。
///
/// 表示モデル・キーエンジン・ジェスチャーエンジン・スクロールドライバーを
/// has-a で所有し、公開 API の委譲と [AnsiTerminalView] への配線のみを行う。
/// 協調オブジェクトはすべて initState で生成（`late final`）する。
/// テストが `AnsiTextViewState()` を直接 new した場合も、静的委譲
/// （[deriveBaseChar]/[isAsciiPrintable]）はインスタンス状態に触れない。
class AnsiTextViewState extends ConsumerState<AnsiTextView>
    implements AnsiGestureHost, AnsiScrollDriverHost {
  final FocusNode _focusNode = FocusNode();
  final ScrollController _horizontalScrollController = ScrollController();

  /// キャレット点滅用（離散トグル）。連続アニメだと毎 vsync 再描画され、
  /// 待機中も 60-120fps を消費するため、500ms ごとに ON/OFF を切り替える。
  late final CaretBlinkController _caretVisible;

  /// 表示モデル（parser・キャッシュ・行高の所有）。
  late final AnsiDisplayModel _content;

  /// キーイベント状態機械（修飾子 4 状態の所有）。
  late final AnsiKeyInputEngine _keyEngine;

  /// タッチ操作状態機械（ズーム・スワイプ・ティックの所有）。
  late final AnsiGestureEngine _gestureEngine;

  /// 垂直スクロールの所有と制御命令。
  late final AnsiScrollDriver _scrollDriver;

  /// 選択モードのリンクタップ解決レジストリ（Phase 5 #15・gamma 設計）。
  ///
  /// 生成・所有は本 State、登録 / 解除は行ウィジェット（AnsiLineRow の
  /// State）が行う。解決は AnsiTerminalView 内のプローブ（registry 直結
  /// 方式）から行われる。`onLinkProbeTap` 合成方式は結線しない（二重起動
  /// 防止・同時結線禁止）。
  final AnsiLinkProbeRegistry _linkProbeRegistry = AnsiLinkProbeRegistry();

  /// 长按选字的命中测试注册表（行 State が自行登记）。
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

  /// herdr 通常表示のリンク重ね合わせのメモ
  /// （入力が同じなら前回の結果を返す）。
  final HerdrHyperlinkReconcileMemo _herdrHyperlinkMemo =
      HerdrHyperlinkReconcileMemo();

  /// herdr スクロールモードのリンク重ね合わせのメモ。
  /// `(cache.generation, cache.revision)` をキーにする
  /// （[ScrollbackLinkCache.revision] のドキュメント参照）。
  final HerdrScrollbackHyperlinkMemo _scrollbackHyperlinkMemo =
      HerdrScrollbackHyperlinkMemo();

  /// 直近の `build()` が計算した本文（herdr のリンク重ね合わせを適用する
  /// **前**の解析済み行）。[bodyLineTexts] が呼ばれたときに初めて
  /// プレーンテキストへ変換する遅延評価（電力方針 #128。設定 OFF・tmux
  /// backend など `bodyLineTexts()` を誰も呼ばない場合は `segments.map((s)=>s.text).join()` のコストを払わない）。
  /// 描画前（`initState` 直後）は `null`。
  List<ParsedLine>? _bodyLineTextsSource;

  /// [bodyLineTexts] の計算結果のメモ（[_bodyLineTextsSource] が
  /// `AnsiDisplayModel.parsedLines` のキャッシュにより同一インスタンスの
  /// ままなら、呼ばれるたびに再計算しない）。
  List<ParsedLine>? _cachedBodyLineTextsSource;
  List<String>? _cachedBodyLineTexts;

  /// 描画に使う解決済みカーソル位置と描画可否。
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
    // 協調オブジェクトは initState / late final で生成する（フィールド
    // 初期化子にしない）。`AnsiTextViewState()` を直接 new するテストが
    // LateInitializationError を起こさないための規約（v2・critique §2.3）。
    _content = AnsiDisplayModel(
      foreground: widget.foregroundColor,
      background: widget.backgroundColor,
    );
    _gestureEngine = AnsiGestureEngine(host: this);
    _keyEngine = AnsiKeyInputEngine();
    _scrollDriver = AnsiScrollDriver(content: _content, host: this);

    // 外部からScrollControllerが渡されていない場合は内部で作成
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
      // 色変更時のみ AnsiParser を再生成しキャッシュを無効化する
      // （現行の parser 再生成→_invalidateCache と等価）。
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
    // 内部で作成した場合のみ破棄
    _scrollDriver.dispose();
    super.dispose();
  }

  // === 公開 API（委譲） ===

  /// ズームをリセット
  void resetZoom() => _gestureEngine.resetZoom();

  /// 現在のズームスケールを取得
  double get currentScale => _gestureEngine.currentScale;

  /// 指定した行インデックスがビューポート最上部に来るよう即座にスクロールする。
  void jumpToLineFromTop(int lineIndex, [int attempt = 0]) =>
      _scrollDriver.jumpToLineFromTop(lineIndex, attempt);

  /// 一番下までスクロール
  Future<void> scrollToBottom() => _scrollDriver.scrollToBottom();

  /// コンテンツ追従で最下部へジャンプする（自動スクロール・Issue #87）。
  void followToBottom([int attempt = 0]) =>
      _scrollDriver.followToBottom(attempt);

  /// 一番上までスクロール
  void scrollToTop() => _scrollDriver.scrollToTop();

  /// カーソル位置までスクロール
  void scrollToCaret() => _scrollDriver.scrollToCaret();

  /// 現在描画中の行の範囲（`AnsiScrollDriver.visibleLineRange` への
  /// 委譲）。
  ({int top, int bottom})? visibleLineRange() =>
      _scrollDriver.visibleLineRange();

  /// 直近の `build()` が計算した本文のプレーンテキスト行
  /// （[_bodyLineTextsSource] 参照）。herdr のリンク重ね合わせを適用する前の
  /// 行数・行内容と一致する（オーバーレイは表示スタイルのみを変え、行数・
  /// テキスト内容自体は変えない）。呼ばれたときに初めて変換する遅延評価
  /// （電力方針 #128）。throw しない・sync・副作用は
  /// このメモの更新のみ。描画前（`initState` 直後）は空リスト。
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

  // === 修飾キートグル（外部からの制御用） ===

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

  /// 単一の ASCII 印字可能文字 (0x20-0x7E) かどうか
  ///
  /// テストから直接参照するため公開している（@visibleForTesting）。
  @visibleForTesting
  static bool isAsciiPrintable(String s) => AnsiKeyComposer.isAsciiPrintable(s);

  /// event.character が非 ASCII（OS 合成文字）の場合に logicalKey から
  /// ASCII 文字を導出する（静的委譲・インスタンス状態不使用）。
  ///
  /// テストから直接参照するため公開している（@visibleForTesting）。
  @visibleForTesting
  String? deriveBaseChar(String keyLabel, {bool shiftPressed = false}) =>
      AnsiKeyComposer.deriveBaseChar(keyLabel, shiftPressed: shiftPressed);

  // === キーイベント（エンジン経由・ライブ参照） ===

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) =>
      _keyEngine.handleKeyEvent(node, event, onKeyInput: widget.onKeyInput);

  // === AnsiGestureHost 実装 ===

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

  // === AnsiScrollDriverHost 実装 ===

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
    // select 専用（4 経路分離・D12）: テキスト選択は選択モードのみ。
    // scrollSend はここに含まれない（SelectionArea 非配置）。
    final isSelectMode = widget.mode == TerminalMode.select;

    return LayoutBuilder(
      builder: (context, constraints) {
        // スクリーンサイズをTerminalDisplayProviderに通知（リサイズダイアログ用）
        // build中のprovider変更は禁止のためフレーム後に実行
        // 値が変わった時のみ更新（無限ループ防止）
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

        // 基本フォントサイズを決定
        late final double baseFontSize;
        if (settings.isAutoFit) {
          // 自動フィット: 画面幅に合わせて計算
          final calcResult = FontCalculator.calculate(
            screenWidth: constraints.maxWidth,
            paneCharWidth: widget.paneWidth,
            fontFamily: settings.fontFamily,
            minFontSize: settings.minFontSize,
          );
          baseFontSize = calcResult.fontSize;
        } else {
          // 手動設定: settings.fontSizeを使用
          baseFontSize = settings.fontSize;
        }

        // ピンチズーム倍率を適用（永続 zoomFactor × 基本サイズ、クランプ）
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

        // ターミナル幅を計算（ズーム後の実サイズ基準）
        final terminalWidth = FontCalculator.calculateTerminalWidth(
          paneCharWidth: widget.paneWidth,
          fontSize: fontSize,
          fontFamily: settings.fontFamily,
        );

        // 幅が画面を超える場合は水平スクロール（ズーム時のはみ出しをパン可能に）
        final needsHorizontalScroll = terminalWidth > constraints.maxWidth;

        // 行データを取得（キャッシュ使用・仮想スクロール用）
        // 选区存在期间使用冻结的源文本，保证选中坐标不随轮询漂移。
        final sourceText = _selectionSourceText ?? widget.text;
        _lastText = sourceText;
        final parsedLines = _content.parsedLines(
          text: sourceText,
          fontSize: fontSize,
          fontFamily: settings.fontFamily,
        );

        // herdr のリンク重ね合わせを適用する**前**の本文（parsedLines）
        // の参照だけを持つ（電力方針 #128）。プレーン
        // テキストへの変換（`segments.map((s)=>s.text).join()`。
        // `herdr_hyperlink_reconciler.dart` と同じ式）は [bodyLineTexts] が
        // 実際に呼ばれたときにだけ行う（遅延評価）。
        _bodyLineTextsSource = parsedLines;

        // herdr 通常表示のリンク重ね合わせ。
        // スクロールモード（select）は通常表示の viewport リンクを重ねず、
        // ScrollbackLinkCache 経由の重ね合わせに切り替える。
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

        // 行に依存しない基本スタイルは1回だけ計算
        // （itemBuilder内での毎フレームGoogleFonts呼び出しを回避）
        final baseTextStyle = TerminalFontStyles.getTextStyle(
          settings.fontFamily,
          fontSize: fontSize,
          height: FontCalculator.lineHeightRatio,
          color: widget.foregroundColor,
        );

        final lineHeight = _content.lineHeight;

        // コンテンツがビューポートに満たない場合、先頭パディングで下端に揃える
        // （履歴が少ないライブ表示でもターミナルとして自然な見た目になる）。
        // コンテンツ高 ≥ ビューポート高ならパディングなし（従来動作を維持）。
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
          // 選択モードのリンクタップ（registry 直結方式・合成先 onLinkProbeTap
          // は結線しない＝二重起動防止）。resolveUrl 後の委譲先は onLinkTap。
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
