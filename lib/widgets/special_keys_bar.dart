import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/custom_keys/custom_key_button.dart';
import '../theme/design_colors.dart';
import 'special_keys_bar_rows.dart';
import 'special_keys_direct_input_engine.dart';
import 'special_keys_modifier_state.dart';
import 'special_keys_row_scrollers.dart';
import 'special_keys_token_view.dart';
import 'special_keys_tmux_composer.dart';

/// 特殊按键栏（遵循 HTML 设计规范）
///
/// 通过 tmux 命令方式发送按键，因此使用
/// tmux send-keys 格式的按键名称。
///
/// 按职责重构（P2）后的组装入口：仅负责连接各协作类与子组件。
/// - DirectInput/IME 状態機械: [SpecialKeysDirectInputEngine]
/// - 软修饰键状态：[SpecialKeysModifierState]
/// - tmux 键名组合：[SpecialKeysTmuxComposer]
/// - 行滚动控制：[SpecialKeysRowScrollers]
/// - token 到按钮的映射：[SpecialKeysTokenView]
/// - 行布局与行组件：[SpecialKeysBarLayout] 及各行组件
/// - 按钮组件集合：[SpecialKeysBarButtons] 下各组件
class SpecialKeysBar extends StatefulWidget {
  /// 发送普通字符按键（字面输入）
  final void Function(String key) onKeyPressed;

  /// 发送特殊按键（tmux 格式，如 Enter、Escape、C-c 等）
  final void Function(String tmuxKey) onSpecialKeyPressed;

  final VoidCallback? onInputTap;
  final bool hapticFeedback;

  /// 是否启用直接输入（DirectInput）模式
  final bool directInputEnabled;

  /// 切换直接输入模式的回调
  final VoidCallback? onDirectInputToggle;

  /// CJK 模式：是否每次 IME 确认输入后都发送全文并清空输入框，
  /// 即沿用旧版（v0.7.0-pre4）的 DirectInput 行为。
  /// 用于规避 iOS 中文等 IME 下的重复发送问题（该开关仅在 iOS 设置页显示）。
  final bool cjkMode;

  /// DirectInput 模式下：按下 Enter 发送后是否保持软键盘打开。
  /// 框架默认在收到 TextInputAction.send 时会 unfocus 收起键盘，因此
  /// 通过在发送后同步调用 requestFocus() 取消 unfocus 来保持键盘（仅对软键盘路径生效）。
  /// （接上句）。
  final bool keepKeyboardOnEnter;

  /// 点击图片传输按钮时的回调
  final VoidCallback? onImagePickRequested;

  /// 自定义按键按钮列表（用户自定义按钮）
  final List<CustomKeyButton> customButtons;

  /// 按键栏的行布局（从上到下排列），每行持有对应的 token 列表。
  final List<List<String>> rows;

  /// 自定义按钮编辑请求（长按触发）
  final void Function(CustomKeyButton)? onCustomButtonEdit;

  /// 打开按钮管理页的请求（点击铅笔图标触发）
  final VoidCallback? onManageButtons;

  /// 向直接输入框请求焦点的信号（每当值变化时触发一次）。
  ///
  /// 用于点击终端区域后恢复软键盘显示；直接输入未启用时不执行任何操作。
  /// （接上句）。
  final ValueListenable<int>? directInputFocusRequests;

  const SpecialKeysBar({
    super.key,
    required this.onKeyPressed,
    required this.onSpecialKeyPressed,
    required this.rows,
    this.onInputTap,
    this.hapticFeedback = true,
    this.directInputEnabled = false,
    this.onDirectInputToggle,
    this.cjkMode = false,
    this.keepKeyboardOnEnter = false,
    this.onImagePickRequested,
    this.customButtons = const [],
    this.onCustomButtonEdit,
    this.onManageButtons,
    this.directInputFocusRequests,
  });

  @override
  State<SpecialKeysBar> createState() => _SpecialKeysBarState();
}

class _SpecialKeysBarState extends State<SpecialKeysBar> {
  /// 软修饰键（CTRL/ALT/SHIFT）按下状态的唯一持有者。
  final SpecialKeysModifierState _modifiers = SpecialKeysModifierState();

  /// 行横向滚动控制器的持有者。
  late final SpecialKeysRowScrollers _scrollers;

  /// DirectInput / IME 状态机的唯一持有者。
  late final SpecialKeysDirectInputEngine _engine;

  /// tmux 键名组合器（发送编排逻辑使用）。
  final SpecialKeysTmuxComposer _composer = const SpecialKeysTmuxComposer();

  /// 根据当前 widget 的运行时参数构建回调值对象。
  /// 只包含回调函数（不含状态；状态由引擎唯一持有）。
  SpecialKeysBarCallbacks _callbacksFor(SpecialKeysBar w) =>
      SpecialKeysBarCallbacks(
        onKeyPressed: w.onKeyPressed,
        onSpecialKeyPressed: w.onSpecialKeyPressed,
        hapticFeedback: w.hapticFeedback,
      );

  @override
  void initState() {
    super.initState();
    _scrollers = SpecialKeysRowScrollers(isActive: () => mounted);
    _engine = SpecialKeysDirectInputEngine(
      modifiers: _modifiers,
      callbacks: _callbacksFor(widget),
      isActive: () => mounted,
    )..attach(directInputEnabled: widget.directInputEnabled);
    _engine
      ..setCjkMode(widget.cjkMode)
      ..setKeepKeyboardOnEnter(widget.keepKeyboardOnEnter);
    _scrollers.sync(widget.rows.length);
    _modifiers.addListener(_onModifiersChanged);
    widget.directInputFocusRequests?.addListener(_onDirectInputFocusRequest);
  }

  /// 将修饰键状态变化同步到界面（ChangeNotifier 触发 setState）。
  void _onModifiersChanged() => setState(() {});

  /// 来自外部的焦点请求：仅在直接输入启用时将焦点交回输入框。
  void _onDirectInputFocusRequest() {
    if (!mounted || !widget.directInputEnabled) return;
    final focusNode = _engine.focusNode;
    if (!focusNode.hasFocus) {
      // 终端自身的 requestFocus 还在排队，先把焦点要回来，否则输入框会失焦。
      focusNode.requestFocus();
      return;
    }
    // 输入框已有焦点但键盘没显示（被系统收起）：requestFocus 是空操作，只发
    // TextInput.show 在真机上也可能弹不出来（引擎没有可显示的输入连接）。
    // 让输入框失焦再聚焦，由框架重建输入连接并显示键盘（与"失焦后点输入框"
    // 同一条路径）。键盘已经显示时什么都不做，避免闪一下。
    final keyboardVisible =
        (MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0) > 0;
    if (keyboardVisible) return;
    focusNode.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.directInputEnabled) focusNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(SpecialKeysBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 【运行时参数传递（设计 v2-1）】无条件在每次构建时将最新 widget 参数传给引擎。
    // 这是维持发送时刻实时读取 widget.keepKeyboardOnEnter / widget.cjkMode /
    // widget.hapticFeedback 语义的必要接线（禁止固定初始值或仅在首次注入）。
    // （接上句）。
    _engine.setCallbacks(_callbacksFor(widget));
    _engine.setCjkMode(widget.cjkMode);
    _engine.setKeepKeyboardOnEnter(widget.keepKeyboardOnEnter);
    if (oldWidget.directInputFocusRequests != widget.directInputFocusRequests) {
      oldWidget.directInputFocusRequests?.removeListener(
        _onDirectInputFocusRequest,
      );
      widget.directInputFocusRequests?.addListener(_onDirectInputFocusRequest);
    }
    // 与上述参数传递不同，这是原有的分支判断所触发的副作用，两者职责不同。
    if (widget.directInputEnabled && !oldWidget.directInputEnabled) {
      _engine.resetToSentinel();
    } else if (!widget.directInputEnabled && oldWidget.directInputEnabled) {
      _engine.clearForDeactivation();
    }
    // 切换 CJK 模式时重置输入框，避免残留上一模式的 delta 状态。
    if (widget.cjkMode != oldWidget.cjkMode && widget.directInputEnabled) {
      _engine.resetToSentinel();
    }
    _scrollers.sync(widget.rows.length);
    // 当某一行新增了 token 时，自动将水平滚动条滚到该行的新增位置（开头或末尾）。
    final shared = widget.rows.length < oldWidget.rows.length
        ? widget.rows.length
        : oldWidget.rows.length;
    for (var row = 0; row < shared; row++) {
      if (widget.rows[row].length > oldWidget.rows[row].length) {
        _scrollers.scheduleScrollToNewToken(
          row,
          atStart: SpecialKeysRowScrollers.grewAtStart(
            oldWidget.rows[row],
            widget.rows[row],
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    widget.directInputFocusRequests?.removeListener(_onDirectInputFocusRequest);
    _modifiers.removeListener(_onModifiersChanged);
    _modifiers.dispose();
    _engine.dispose();
    _scrollers.dispose();
    super.dispose();
  }

  /// 发送特殊按键（tmux 格式）。
  /// 严格按「震动反馈 → 消费修饰键 → 组合键名（交给 composer）→ 触发回调」的顺序执行。
  void _sendSpecialKey(String tmuxKey) {
    if (widget.hapticFeedback) {
      HapticFeedback.lightImpact();
    }

    final consumed = _modifiers.consumeAll();
    widget.onSpecialKeyPressed(
      _composer.composeSpecial(
        tmuxKey,
        shift: consumed.contains('S'),
        ctrl: consumed.contains('C'),
        alt: consumed.contains('M'),
      ),
    );
  }

  /// 发送 ^C（不与修饰键组合，发送后清除修饰键按下状态）。
  void _sendInterrupt() {
    if (widget.hapticFeedback) {
      HapticFeedback.lightImpact();
    }
    _modifiers.clearAll();
    widget.onSpecialKeyPressed('C-c');
  }

  /// 发送普通字符按键（按字面字符发送）。
  /// 带修饰键的单字符按 tmux 格式组合（交给 composer），其余按字面字符直接发送。
  void _sendLiteralKey(String key) {
    if (widget.hapticFeedback) {
      HapticFeedback.lightImpact();
    }

    final consumed = _modifiers.consumeAll();
    final composed = _composer.composeLiteral(
      key,
      shift: consumed.contains('S'),
      ctrl: consumed.contains('C'),
      alt: consumed.contains('M'),
    );
    if (composed != null) {
      widget.onSpecialKeyPressed(composed);
      return;
    }

    // 无修饰键时按字面字符直接发送
    widget.onKeyPressed(key);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    final layout = SpecialKeysBarLayout.compute(
      widget.rows,
      directInputEnabled: widget.directInputEnabled,
      hasImage: widget.onImagePickRequested != null,
    );
    final tokenView = SpecialKeysTokenView(
      modifiers: _modifiers,
      callbacks: _callbacksFor(widget),
      customButtons: widget.customButtons,
      directInputEnabled: widget.directInputEnabled,
      onInputTap: widget.onInputTap,
      onDirectInputToggle: widget.onDirectInputToggle,
      onImagePickRequested: widget.onImagePickRequested,
      onCustomButtonEdit: widget.onCustomButtonEdit,
      sendSpecialKey: _sendSpecialKey,
      sendLiteralKey: _sendLiteralKey,
    );
    final visibleRows = layout.visibleRows;
    final pencilHost = layout.pencilHost;

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? DesignColors.footerBackground
            : DesignColors.footerBackgroundLight,
        border: Border(top: BorderSide(color: colorScheme.outline, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var row = 0; row < visibleRows.length; row++)
              _buildRow(
                row,
                visibleRows[row],
                hostsPencil: row == pencilHost,
                tokenView: tokenView,
              ),
            if (pencilHost < 0) _buildPencilOnlyRow(tokenView: tokenView),
            if (widget.directInputEnabled) DirectInputRow(engine: _engine),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  /// 绘制一行。仅当该行内容与默认布局完全一致时使用原有的固定绘制方式，
  /// 否则使用通用的横向滚动行（只按行内容判断，不依赖行号）。
  Widget _buildRow(
    int row,
    List<String> tokens, {
    required bool hostsPencil,
    required SpecialKeysTokenView tokenView,
  }) {
    final stored = widget.rows[row];
    if (listEquals(stored, CustomKeyRows.standardRow1)) {
      return LegacyModifierRow(
        withManageButton: hostsPencil,
        modifiers: _modifiers,
        onManage: widget.onManageButtons,
        onInterrupt: _sendInterrupt,
        hapticFeedback: widget.hapticFeedback,
        sendSpecialKey: _sendSpecialKey,
        sendLiteralKey: _sendLiteralKey,
      );
    }
    if (listEquals(stored, CustomKeyRows.standardRow2) && !hostsPencil) {
      return LegacyNavigationRow(
        directInputEnabled: widget.directInputEnabled,
        onImagePickRequested: widget.onImagePickRequested,
        onDirectInputToggle: widget.onDirectInputToggle,
        onInputTap: widget.onInputTap,
        hapticFeedback: widget.hapticFeedback,
        sendSpecialKey: _sendSpecialKey,
        sendLiteralKey: _sendLiteralKey,
      );
    }
    return _buildGenericTokenRow(
      tokens: tokens,
      height: 32,
      scrollController: _scrollers.controllerAt(row),
      showManageButton: hostsPencil,
      tokenView: tokenView,
    );
  }

  /// 当没有任何可绘制的 token 行时的兜底占位行（仅显示铅笔管理按钮）。
  Widget _buildPencilOnlyRow({required SpecialKeysTokenView tokenView}) =>
      _buildGenericTokenRow(
        tokens: const <String>[],
        height: 32,
        scrollController: null,
        showManageButton: true,
        tokenView: tokenView,
      );

  /// 通用横向滚动行（用 [SpecialKeysTokenView] 绘制 token 列表）。
  Widget _buildGenericTokenRow({
    required List<String> tokens,
    required double height,
    ScrollController? scrollController,
    required bool showManageButton,
    required SpecialKeysTokenView tokenView,
  }) {
    return GenericTokenRow(
      tokens: tokens,
      height: height,
      scrollController: scrollController,
      showManageButton: showManageButton,
      onManage: widget.onManageButtons,
      hapticFeedback: widget.hapticFeedback,
      tokenView: tokenView,
    );
  }
}
