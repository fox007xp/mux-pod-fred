import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'special_keys_modifier_state.dart';
import 'special_keys_tmux_composer.dart';

/// 特殊键盘回调函数的值对象集合。
///
/// 只持有回调函数（不含状态。状态由引擎唯一持有）。
/// cjkMode / keepKeyboardOnEnter 属于状态标志不放在此处，
/// 引擎的 [SpecialKeysDirectInputEngine.setCjkMode] /
/// 由 [SpecialKeysDirectInputEngine.setKeepKeyboardOnEnter] 持有。
class SpecialKeysBarCallbacks {
  const SpecialKeysBarCallbacks({
    required this.onKeyPressed,
    required this.onSpecialKeyPressed,
    required this.hapticFeedback,
  });

  /// 发送字面按键（普通字符）
  final void Function(String key) onKeyPressed;

  /// 发送特殊键（tmux 格式：Enter、Escape、C-c 等）
  final void Function(String tmuxKey) onSpecialKeyPressed;

  /// 触感震动反馈（动态引用：每次 setCallbacks 都会刷新）
  final bool hapticFeedback;
}

/// DirectInput / IME 状态机。
///
/// TextEditingController、FocusNode、sentinel、增量发送、组合跟踪等
/// 防重复输入与外接键盘按键事件的唯一处理入口。
/// 也是状态标志（cjkMode / keepKeyboardOnEnter）的唯一持有方，
/// 运行时传递用 setter（[setCallbacks] / [setCjkMode] / [setKeepKeyboardOnEnter]）
/// 属性。在组合根 State 的 didUpdateWidget 中每次都（无条件）将最新值
/// 传播生效（保持发送时读取最新回调的语义）。
class SpecialKeysDirectInputEngine {
  SpecialKeysDirectInputEngine({
    required SpecialKeysModifierState modifiers,
    required SpecialKeysBarCallbacks callbacks,
    required bool Function() isActive,
  }) : _modifiers = modifiers,
       _callbacks = callbacks,
       _isActive = isActive;

  final SpecialKeysModifierState _modifiers;
  final SpecialKeysTmuxComposer _composer = const SpecialKeysTmuxComposer();
  SpecialKeysBarCallbacks _callbacks;
  final bool Function() _isActive;

  /// 拦截 dispose 后执行 postFrame 的双重保护（与 isActive 配合）
  bool _disposed = false;

  final TextEditingController _directInputController = TextEditingController();
  final FocusNode _directInputFocusNode = FocusNode();

  /// DirectInput：已发送到终端的可见文本（用于增量发送）
  /// 为了在保留输入框文本的同时只发送新增部分而记录
  String _sentText = '';

  /// 当前是否正处于输入法组字状态
  bool _isComposing = false;

  /// IME 组合中的最新文本（用于 iOS 重复插入检测）
  /// 当 iOS 自动确认返回比 composing 文本更长的文本时，
  /// 以 composing 文本为准去除多余重复部分
  String? _lastComposingText;

  /// DirectInput 模式下用于检测 Backspace 的 sentinel 字符（零宽空格）
  /// 在 iOS/iPadOS 上，TextField 为空时按 Backspace 不会发出 KeyDownEvent，
  /// 不会生成新文本，因此始终保持 sentinel 占位，通过删除占位符识别 Backspace
  static const String _sentinel = '\u200B';

  /// sentinel 重置中防止重入的标志
  bool _isResettingController = false;

  /// 防重复输入：上次由 _handleKeyEvent 处理的时间戳
  /// 在 iPad 外接键盘下，Flutter KeyEvent 与 iOS 文本输入会
  /// 避免同一按键被处理两次，用时间戳去重抑制
  DateTime? _lastKeyEventHandledAt;

  /// CJK 模式：每次输入法确认时发送全文并清空输入框。
  /// 运行时同步：每次通过 didUpdateWidget 调用 [setCjkMode] 更新。
  bool _cjkMode = false;

  /// DirectInput：发送 Enter 后是否保持软键盘打开。
  /// 运行时同步：每次通过 didUpdateWidget 调用 [setKeepKeyboardOnEnter] 更新。
  bool _keepKeyboardOnEnter = false;

  TextEditingController get controller => _directInputController;
  FocusNode get focusNode => _directInputFocusNode;

  /// 运行时参数同步的正式通道。在 didUpdateWidget 中每次（无条件）调用并
  /// 同步最新 widget 参数值（禁止固定初始值或仅在首次注入）。
  void setCallbacks(SpecialKeysBarCallbacks callbacks) =>
      _callbacks = callbacks;

  void setCjkMode(bool value) => _cjkMode = value;

  void setKeepKeyboardOnEnter(bool value) => _keepKeyboardOnEnter = value;

  /// 相当于 initState：先设 sentinel 值再挂监听
  /// （保持现有 initState 中的执行顺序）。
  void attach({required bool directInputEnabled}) {
    if (directInputEnabled) {
      _directInputController.value = TextEditingValue(
        text: _sentinel,
        selection: TextSelection.collapsed(offset: _sentinel.length),
      );
    }
    _directInputController.addListener(handleTextChanged);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _directInputController.removeListener(handleTextChanged);
    _directInputController.dispose();
    _directInputFocusNode.dispose();
  }

  /// DirectInput：文本变更时的处理
  /// 通过 sentinel 方案检测 Backspace（兼容 iOS/iPadOS）
  void handleTextChanged() {
    if (_isResettingController) return;

    final text = _directInputController.text;
    final value = _directInputController.value;

    // composing 非空 = 处于 IME 转换中
    _isComposing = value.composing.isValid && !value.composing.isCollapsed;

    if (_isComposing) {
      // Record composing text for iOS duplicate detection
      _lastComposingText = text.replaceAll(_sentinel, '');

      // Samsung IME composing workaround:
      // Samsung (and some Android IMEs) treat English letters as composing,
      // so composing=false may NEVER arrive while the user keeps typing.
      // When a modifier (CTRL/ALT) is active, intercept the first composing
      // character immediately instead of waiting for composing to end.
      // Guards:
      //   - length == 1: only the first composing char (avoids accumulated repeats)
      //   - ASCII letter regex: don't intercept Korean (ㅊ) or other non-ASCII composing
      if ((_modifiers.ctrl || _modifiers.alt) &&
          _lastComposingText!.length == 1) {
        final char = _lastComposingText!;
        if (RegExp(r'^[A-Za-z]$').hasMatch(char)) {
          if (_callbacks.hapticFeedback) {
            HapticFeedback.lightImpact();
          }
          // 先消费修饰键（按 Ctrl→Meta 顺序）再以 tmux 格式合成发送
          final ctrl = _modifiers.consumeCtrl();
          final alt = _modifiers.consumeAlt();
          _callbacks.onSpecialKeyPressed(
            _composer.composeSpecial(
              char.toLowerCase(),
              shift: false,
              ctrl: ctrl,
              alt: alt,
            ),
          );
          _lastComposingText = null;
          resetToSentinel();
          return;
        }
      }

      return;
    }

    // Sentinel 被删 = 全部文本已删除（兼容 iOS/iPadOS 的 Backspace 检测）
    if (text.isEmpty) {
      _lastComposingText = null;
      _sendDirectBackspace();
      resetToSentinel();
      return;
    }

    // 去掉 Sentinel 获取实际输入文本
    final actualText = text.replaceAll(_sentinel, '');

    // CJK 模式（v0.7.0-pre4 行为）：确认文本全文发送后恢复到 sentinel
    // 执行清空。为避免输入框残留文本触发 iOS 自动纠错（".."→"‥"）
    // 等系统行为不生效，输入法确认时的重复插入也会通过与组合文本比对剔除。
    if (_cjkMode) {
      if (actualText.isEmpty) return;

      // 外接键盘防重复输入：已由 _handleKeyEvent 处理则跳过
      if (_isRecentKeyEventHandled()) {
        _lastComposingText = null;
        resetToSentinel();
        return;
      }

      // iOS 重复检测：确认文本比 composing 文本更长且
      // 若以 composing 文本开头则视为 iOS 重复插入，使用 composing 文本
      String textToSend = actualText;
      if (_lastComposingText != null &&
          actualText.length > _lastComposingText!.length &&
          actualText.startsWith(_lastComposingText!)) {
        textToSend = _lastComposingText!;
      }
      _lastComposingText = null;

      // Send modifier+key when CTRL/ALT is active (non-composing path)
      // This handles IMEs that commit without composing (e.g. Gboard English)
      // tmux format: C-c (Ctrl+C), M-a (Alt+A), C-M-x (Ctrl+Alt+X)
      if ((_modifiers.ctrl || _modifiers.alt) &&
          textToSend.length == 1 &&
          RegExp(r'^[A-Za-z]$').hasMatch(textToSend)) {
        if (_callbacks.hapticFeedback) {
          HapticFeedback.lightImpact();
        }
        final ctrl = _modifiers.consumeCtrl();
        final alt = _modifiers.consumeAlt();
        _callbacks.onSpecialKeyPressed(
          _composer.composeSpecial(
            textToSend.toLowerCase(),
            shift: false,
            ctrl: ctrl,
            alt: alt,
          ),
        );
      } else {
        _callbacks.onKeyPressed(textToSend);
      }

      // 发送后重置为 sentinel 占位符
      resetToSentinel();
      return;
    }

    // 外接键盘防重复输入：已由 _handleKeyEvent 处理则跳过
    if (_isRecentKeyEventHandled()) {
      _lastComposingText = null;
      // 按键侧已发送，因此保留输入框文本并将其记为已发送
      _sentText = actualText;
      return;
    }

    // 若文本没有变化（输入法噪声事件）则不做处理
    if (actualText == _sentText) return;
    _lastComposingText = null;

    // 增量发送：只发送与已发送文本去掉公共前缀后的差值部分。
    // 在输入框保留文本可见的同时逐次发送新增部分，
    // 被删除的字符逐个发送 BSpace 退格键。
    var common = 0;
    final minLen = _sentText.length < actualText.length
        ? _sentText.length
        : actualText.length;
    while (common < minLen && _sentText[common] == actualText[common]) {
      common++;
    }
    final removed = _sentText.length - common;
    final appended = actualText.substring(common);

    if (removed > 0) {
      for (var r = 0; r < removed; r++) {
        _sendDirectBackspace();
      }
    }

    if (appended.isNotEmpty) {
      // Send modifier+key when CTRL/ALT is active (non-composing path)
      // This handles IMEs that commit without composing (e.g. Gboard English)
      // tmux format: C-c (Ctrl+C), M-a (Alt+A), C-M-x (Ctrl+Alt+X)
      if ((_modifiers.ctrl || _modifiers.alt) &&
          appended.length == 1 &&
          RegExp(r'^[A-Za-z]$').hasMatch(appended)) {
        if (_callbacks.hapticFeedback) {
          HapticFeedback.lightImpact();
        }
        final ctrl = _modifiers.consumeCtrl();
        final alt = _modifiers.consumeAlt();
        _callbacks.onSpecialKeyPressed(
          _composer.composeSpecial(
            appended.toLowerCase(),
            shift: false,
            ctrl: ctrl,
            alt: alt,
          ),
        );

        // 从输入框移除已作为修饰键消费的字符，保持与可见文本一致
        final kept = actualText.substring(0, common);
        _isResettingController = true;
        _directInputController.value = TextEditingValue(
          text: _sentinel + kept,
          selection: TextSelection.collapsed(offset: kept.length + 1),
        );
        _isResettingController = false;
        _sentText = kept;
        return;
      }

      _callbacks.onKeyPressed(appended);
    }

    _sentText = actualText;
  }

  /// DirectInput：通过软键盘 Enter（发送）触发
  void handleSubmitted(String value) {
    // 外接键盘防重复输入：已由 _handleKeyEvent 处理则跳过
    if (_isRecentKeyEventHandled()) return;

    if (_callbacks.hapticFeedback) {
      HapticFeedback.lightImpact();
    }
    _callbacks.onSpecialKeyPressed('Enter');
    resetToSentinel();

    // 「按 Enter 不收起键盘」设置：
    // unfocus() 通过微任务生效（focus_manager._markNextFocus），因此
    // 可在 onSubmitted 内通过同步 requestFocus() 实际取消，输入框
    // 完全不丢失焦点。Flutter 框架明确支持这种模式
    // （对应 editable_text.dart L3899-3906：在 onSubmitted 内恢复焦点时
    // _restartConnectionIfNeeded 会重建连接、保持键盘打开并重置）。
    // 此处 keepKeyboardOnEnter 读取运行时同步的最新值（setter 更新后的值）。
    if (_keepKeyboardOnEnter) {
      _directInputFocusNode.requestFocus();
    }
  }

  /// DirectInput：发送 Backspace 键
  void _sendDirectBackspace() {
    if (_callbacks.hapticFeedback) {
      HapticFeedback.lightImpact();
    }
    _callbacks.onSpecialKeyPressed('BSpace');
  }

  /// DirectInput：重置为 sentinel（用于检测 Backspace）
  ///
  /// 通过将解除 _isResettingController 延迟到下一帧，
  /// 吸收 iOS 平台在 IME 确认时发来的延迟文本更新。
  /// 若 PostFrameCallback 中 controller 被覆写则再次重置为 sentinel。
  void resetToSentinel() {
    _sentText = '';
    _isResettingController = true;
    _directInputController.value = TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: _sentinel.length),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 由根组件存活替代判断（isActive）与 dispose 后拦截（_disposed）组成的双重保护
      // 双重保护（设计文档 v2 §7 风险 3）。
      if (!_isActive() || _disposed) return;
      final currentValue = _directInputController.value;
      final hasActiveComposing =
          currentValue.composing.isValid && !currentValue.composing.isCollapsed;
      // 组合进行中尊重 iOS 输入，不再次重置
      if (!hasActiveComposing && _directInputController.text != _sentinel) {
        _directInputController.value = TextEditingValue(
          text: _sentinel,
          selection: TextSelection.collapsed(offset: _sentinel.length),
        );
      }
      _isResettingController = false;
    });
  }

  /// 关闭路径：关闭 DirectInput 时清空输入框
  /// （保持同步触发守卫顺序：先检查守卫 → 清空输入 → 解除守卫 → 重置增量状态）。
  void clearForDeactivation() {
    _isResettingController = true;
    _directInputController.clear();
    _isResettingController = false;
    _sentText = '';
  }

  /// 防重复输入：标记已由 _handleKeyEvent 处理过
  void _markKeyEventHandled() {
    _lastKeyEventHandledAt = DateTime.now();
  }

  /// 防重复输入：最近 100ms 内是否已被 _handleKeyEvent 处理
  bool _isRecentKeyEventHandled() {
    if (_lastKeyEventHandledAt == null) return false;
    return DateTime.now().difference(_lastKeyEventHandledAt!) <
        const Duration(milliseconds: 100);
  }

  /// 外接键盘特殊按键发送（带去抖防抖）
  void _sendHwSpecialKey(String baseKey) {
    _markKeyEventHandled();
    if (_callbacks.hapticFeedback) {
      HapticFeedback.lightImpact();
    }
    _callbacks.onSpecialKeyPressed(_composer.applyHardwareModifiers(baseKey));
    // 使用外接键盘时重置软键盘修饰键锁定状态
    _modifiers.clearAll();
  }

  /// 按键事件处理器（用于外接键盘：捕获所有特殊按键）
  KeyEventResult handleHardwareKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    // IME 转换中不处理按键事件
    if (_isComposing) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;

    // 处理 Ctrl + A-Z 快捷键（Cmd/Meta 不当作 Ctrl）
    final isCtrlPressed = HardwareKeyboard.instance.isControlPressed;
    if (isCtrlPressed) {
      final keyLabel = key.keyLabel;
      if (keyLabel.length == 1 && RegExp(r'^[A-Za-z]$').hasMatch(keyLabel)) {
        _markKeyEventHandled();
        if (_callbacks.hapticFeedback) {
          HapticFeedback.lightImpact();
        }
        _callbacks.onSpecialKeyPressed('C-${keyLabel.toLowerCase()}');
        _modifiers.clearAll();
        return KeyEventResult.handled;
      }
    }

    // Cmd/Meta + A-Z 作为 M- 发送（用户要求作为 Meta/Super 传递）
    final isMetaPressed = HardwareKeyboard.instance.isMetaPressed;
    if (isMetaPressed) {
      final keyLabel = key.keyLabel;
      if (keyLabel.length == 1 && RegExp(r'^[A-Za-z]$').hasMatch(keyLabel)) {
        _markKeyEventHandled();
        if (_callbacks.hapticFeedback) {
          HapticFeedback.lightImpact();
        }
        _callbacks.onSpecialKeyPressed('M-${keyLabel.toLowerCase()}');
        _modifiers.clearAll();
        return KeyEventResult.handled;
      }
    }

    // Enter 键
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _markKeyEventHandled();
      _sendDirectEnterAndClear();
      _modifiers.clearAll();
      return KeyEventResult.handled;
    }

    // Backspace 键：通过 sentinel 方案在 _onDirectInputChanged 中处理
    if (key == LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }

    // 映射表内注册的特殊按键（Escape/Tab/方向键/导航键/F1-F12）
    final tmuxKey = SpecialKeysTmuxComposer.hwSpecialKeyMap[key];
    if (tmuxKey != null) {
      _sendHwSpecialKey(tmuxKey);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  /// DirectInput：发送 Enter 键并重置输入框
  void _sendDirectEnterAndClear() {
    if (_callbacks.hapticFeedback) {
      HapticFeedback.lightImpact();
    }
    _callbacks.onSpecialKeyPressed('Enter');
    resetToSentinel();
  }
}
