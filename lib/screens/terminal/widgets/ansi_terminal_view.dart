import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../../services/tmux/pane_navigator.dart';
import 'ansi_link_probe.dart';
import 'ansi_terminal_model.dart';
import 'ansi_terminal_overlays.dart';

/// ターミナルのビューツリー合成（P3-2・状態なし）。
///
/// ListView の構築・水平スクロール・モード別ラッパー（scrollSend / zoom /
/// select / normal）をすべて現行の build と同一のツリー形状・Key で再現する。
/// [AnsiLineRow] の生成は [rowBuilder] で受け取る。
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

  /// 選択モードのリンクタップ解決レジストリ（Issue #61・Phase 5 #15）。
  ///
  /// 行ウィジェット（AnsiLineRow）が登録した解決経由でタップ位置の url を
  /// 得る。null（かつ [onLinkProbeTap] も未結線）ならプローブを配置せず
  /// 従来挙動のまま。
  final AnsiLinkProbeRegistry? probeRegistry;

  /// 選択モードのリンク解決後の起動コーディネータ委譲先（#15）。
  ///
  /// [probeRegistry] 直結方式（本ウィジェット内で resolveUrl → 委譲）で
  /// 使用する。引数 url String null 不可・sync（内部で async 実行）・
  /// 失敗時 throw しない・副作用はコーディネータ側（§L4 コーディネータ行）。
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

  /// プローブ検出タップの合成済み委譲先（global 位置・#15）。
  ///
  /// 非結線なら本ウィジェット内のレジストリ直結方式へフォールバックする。
  /// 引数 タップ global 位置 null 不可・sync・失敗時 throw せず url 未解決
  /// （null）として握りつぶし・副作用なし（解決後のコーディネータ呼び出しを
  /// 除く）（§L4 プローブ行）。両方式の同時結線は二重起動防止のため行わない。
  final void Function(Offset globalPosition)? onLinkProbeTap;

  /// プローブ検出タップの解決・委譲（Phase 5 #15）。
  ///
  /// [onLinkProbeTap] 結線時は合成済み先へ委譲（解決側は呼び出し元が持つ・
  /// 二重起動防止）。未結線時は [probeRegistry] から解決し [onLinkTap] へ
  /// 渡す（url 未解決は握りつぶし・クラッシュしない）。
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
    // 仮想スクロール対応のListView.builder
    Widget listWidget = ListView.builder(
      controller: verticalController,
      // コンテンツ不足時のみ下端アライン用の先頭パディングを付与。
      // scrollSend はローカルスクロールを完全無効化（D5: アプリ送信専用モード）。
      padding: padding,
      physics: physics,
      itemCount: itemCount,
      // 固定の行高さを使用してスクロール計算を高速化
      itemExtent: itemExtent,
      // RepaintBoundaryを自動追加
      addRepaintBoundaries: true,
      itemBuilder: rowBuilder,
    );

    // 水平スクロールが必要な場合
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

    // scrollSend: 1 本指ドラッグ認識子を zoom 認識子より「内側（深い hit-test）」
    // に置く（B5 実測: 外側に置くと gesture arena の競合で連続 Update が欠落
    // するため。内側なら ListView 同様に 1 本指ドラッグが先に勝利する）。
    // onTap は配置しない（タップ認識子がドラッグの連続 Update を欠落させる
    // ため・B5 実測）。2 本指操作は Listener でポインタ数監視して抑止（M5）。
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

    // ピンチズーム + 2本指スワイプ（全モード維持・L0-a #5）
    // ※ scrollSend 中は zoom 認識子を無効化する（Phase 3 #6 分岐・B5 実測）:
    //   `_EagerScaleGestureRecognizer` が gesture arena に参加すると 1 本指
    //   ドラッグの連続 Update が欠落し、送信ティックが不足することを widget
    //   テストで確認した（競合実測 = 無効化分岐の適用条件・L0-a #5）。
    //   scrollSend 中のズームはモードを抜けてから行う。
    if (zoomEnabled && mode != TerminalMode.scrollSend) {
      // RawGestureDetectorで2本指検出時にgesture arenaを強制勝利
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

    // select モード: 履歴閲覧 + アプリ実装の文本選択（长按即选字）。
    // Flutter 標準の SelectionArea は本プロジェクトの Flutter バージョンでは
    // ListView 内の長押し選字が位置によって不成立になるため使わない。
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
      // 選択モードのリンクタッププローブ（🤝#3・Phase 5 #15）: gesture arena
      // に参加しない生ポインタリスナで「slop 未満・長押し未満の down→up」を
      // タップと判定し、行ウィジェットが登録した RenderParagraph からヒット
      // 位置の url を解決して起動コーディネーターへ渡す。長押し選択・ドラッグ
      // 選択は検出対象外。registry / 合成先のいずれも
      // 未結線ならプローブを配置せず従来挙動のまま。
      if (probeRegistry != null || onLinkProbeTap != null) {
        selectWidget = AnsiSelectModeTapProbe(
          onTapUp: _handleProbeTap,
          child: selectWidget,
        );
      }
      // 操作条はプローブの外（上層）に置く：押下時に下の行のリンクを
      // 解決させない。Stack は操作条が無くても常に挟む：ツリー形状が変わると
      // リストが再構築され、スクロール位置が先頭に戻る。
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

    // scrollSend モード: アプリへスクロール送信専用（D5）。
    // - ローカルスクロール無効（NeverScrollableScrollPhysics・上で適用）
    // - テキスト選択なし（SelectionArea 非配置）
    // - ホールド+スワイプ無効（longPress ハンドラを配置しない）
    // - 2 本指スワイプ無効（_onScaleEnd ガード + ポインタ数監視・M5。ピンチは維持）
    // - Focus 追加（物理キーボード PgUp/PgDn 送信用・現状 normal 分岐のみのため）
    // - 1 本指ドラッグ → ティック換算 → onScrollSendTicks で TerminalScreen へ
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

    // 通常モード：キーボード入力をハンドリング
    // ホールド+スワイプで矢印キー入力対応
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
              // ホールド+スワイプオーバーレイ
              if (isLongPressing)
                AnsiSwipeOverlay(
                  isLongPressing: isLongPressing,
                  lastSwipeDirection: lastSwipeDirection,
                ),
              // 2本指スワイプオーバーレイ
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

/// 先頭ポインタ（最初の 1 本）がキャンセルされたときだけ [onCancel] を呼ぶ。
///
/// 2 本目の指がキャンセルされても 1 本目の長按 / 選字は中断しない。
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

/// 2本指以上を検出した場合、gesture arenaを強制的に勝ち取るScaleGestureRecognizer。
///
/// 通常のScaleGestureRecognizerは内部のSingleChildScrollViewの
/// HorizontalDragGestureRecognizerにarenaで負けてしまう。
/// このクラスは2本指検出時にrejectGesture()をacceptGesture()にオーバーライドし、
/// arenaを強制勝利する。1本指の場合はsuper.rejectGesture()で通常通り
/// ScrollViewに譲るため、1本指スクロールは影響を受けない。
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
