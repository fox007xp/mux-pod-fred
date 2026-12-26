import 'package:flutter/material.dart';

import '../services/custom_keys/custom_key_button.dart';
import 'custom_key_button_widget.dart';
import 'special_keys_bar_buttons.dart';
import 'special_keys_bar_tool_buttons.dart';
import 'special_keys_direct_input_engine.dart';
import 'special_keys_modifier_state.dart';

/// 负责 token 到按钮组件的解析（18 种内置开关、`ck:` 自定义按钮解析与宽度计算）以及
/// 模式相关的可见性规则管理。
///
/// 自身不持有状态，由组装入口的 State 在每次构建时注入最新的 widget 参数，
/// 作为一次性的配置对象使用。
class SpecialKeysTokenView {
  SpecialKeysTokenView({
    required this.modifiers,
    required this.callbacks,
    required this.customButtons,
    required this.directInputEnabled,
    required this.sendSpecialKey,
    required this.sendLiteralKey,
    this.onInputTap,
    this.onDirectInputToggle,
    this.onImagePickRequested,
    this.onCustomButtonEdit,
  });

  /// 软修饰键状态（用于修饰键 token 的按下态显示，以及自定义按钮点击后的
  /// 修饰键重置）。
  final SpecialKeysModifierState modifiers;

  /// 回调参数值对象（用于发送与震动反馈，不含状态）。
  final SpecialKeysBarCallbacks callbacks;

  final List<CustomKeyButton> customButtons;
  final bool directInputEnabled;

  /// 特殊键发送回调（包含修饰键消费逻辑，由组装入口提供）。
  final void Function(String tmuxKey) sendSpecialKey;

  /// 普通字符发送回调（包含修饰键消费逻辑，由组装入口提供）。
  final void Function(String key) sendLiteralKey;

  final VoidCallback? onInputTap;
  final VoidCallback? onDirectInputToggle;
  final VoidCallback? onImagePickRequested;
  final void Function(CustomKeyButton)? onCustomButtonEdit;

  /// 应用模式相关的跳过规则后得到的可见 token 列表。
  /// 纯函数（可独立单元测试）。
  static List<String> visibleOf(
    List<String> tokens, {
    required bool directInputEnabled,
    required bool hasImage,
  }) => tokens
      .where(
        (t) => shouldRender(
          t,
          directInputEnabled: directInputEnabled,
          hasImage: hasImage,
        ),
      )
      .toList();

  /// 模式相关的 token 过滤（input / num1..num4 / image）。
  /// 纯函数（可独立单元测试）。
  static bool shouldRender(
    String token, {
    required bool directInputEnabled,
    required bool hasImage,
  }) {
    if (token == 'input') return !directInputEnabled;
    if (CustomKeyRows.directInputExtras.contains(token)) {
      return directInputEnabled;
    }
    if (token == 'image') return hasImage;
    return true;
  }

  /// 无论标准 token 还是自定义 token，都负责绘制单个 token 按钮。
  /// [height] 为自定义按钮高度（第 0、1 行为 32，第 2 行为 36）。
  Widget build(BuildContext context, String token, {required double height}) {
    switch (token) {
      case 'esc':
        return SpecialKeyButton(
          label: 'ESC',
          onTap: () => sendSpecialKey('Escape'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 40,
        );
      case 'tab':
        return SpecialKeyButton(
          label: 'TAB',
          onTap: () => sendSpecialKey('Tab'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 40,
        );
      case 'ctrl':
        return ModifierButton(
          label: 'CTRL',
          isPressed: modifiers.ctrl,
          onPressed: modifiers.toggleCtrl,
          hapticFeedback: callbacks.hapticFeedback,
          width: 44,
        );
      case 'ctrl_c':
        return SpecialKeyButton(
          label: '^C',
          onTap: () {
            modifiers.clearAll();
            callbacks.onSpecialKeyPressed('C-c');
          },
          hapticFeedback: callbacks.hapticFeedback,
          width: 40,
        );
      case 'alt':
        return ModifierButton(
          label: 'ALT',
          isPressed: modifiers.alt,
          onPressed: modifiers.toggleAlt,
          hapticFeedback: callbacks.hapticFeedback,
          width: 44,
        );
      case 'shift':
        return ModifierButton(
          label: 'SHIFT',
          isPressed: modifiers.shift,
          onPressed: modifiers.toggleShift,
          hapticFeedback: callbacks.hapticFeedback,
          width: 48,
        );
      case 'enter':
        return EnterKeyButton(
          onTap: () => sendSpecialKey('Enter'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 56,
        );
      case 'senter':
        return ShiftEnterKeyButton(
          onTap: () => sendSpecialKey('S-Enter'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 56,
        );
      case 'slash':
        return LiteralKeyButton(
          label: '/',
          onTap: () => sendLiteralKey('/'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 32,
        );
      case 'dash':
        return LiteralKeyButton(
          label: '-',
          onTap: () => sendLiteralKey('-'),
          hapticFeedback: callbacks.hapticFeedback,
          width: 32,
        );
      // Without this there is no way to erase anything typed from this bar:
      // its literal keys go straight into the pane, and the phone keyboard is
      // only reachable in Direct Input mode.
      case 'bspace':
        return NavigationKeyButton(
          label: '\u232b',
          onTap: () => sendSpecialKey('BSpace'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'pgup':
        return NavigationKeyButton(
          label: 'PgUp',
          onTap: () => sendSpecialKey('PPage'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'pgdn':
        return NavigationKeyButton(
          label: 'PgDn',
          onTap: () => sendSpecialKey('NPage'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'left':
        return ArrowKeyButton(
          icon: Icons.arrow_left,
          onTap: () => sendSpecialKey('Left'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'up':
        return ArrowKeyButton(
          icon: Icons.arrow_drop_up,
          onTap: () => sendSpecialKey('Up'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'down':
        return ArrowKeyButton(
          icon: Icons.arrow_drop_down,
          onTap: () => sendSpecialKey('Down'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'right':
        return ArrowKeyButton(
          icon: Icons.arrow_right,
          onTap: () => sendSpecialKey('Right'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'image':
        return SpecialKeysImageButton(
          onTap: onImagePickRequested,
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'di_toggle':
        return DirectInputToggleButton(
          isEnabled: directInputEnabled,
          onTap: onDirectInputToggle,
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'input':
        return SizedBox(width: 64, child: CmdInputButton(onTap: onInputTap));
      case 'num1':
        return NumberKeyButton(
          label: '1',
          onTap: () => sendLiteralKey('1'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'num2':
        return NumberKeyButton(
          label: '2',
          onTap: () => sendLiteralKey('2'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'num3':
        return NumberKeyButton(
          label: '3',
          onTap: () => sendLiteralKey('3'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      case 'num4':
        return NumberKeyButton(
          label: '4',
          onTap: () => sendLiteralKey('4'),
          hapticFeedback: callbacks.hapticFeedback,
        );
      default:
        final button = _buttonForToken(token);
        if (button == null) return const SizedBox.shrink();
        return SizedBox(
          width: _labelWidth(button.label),
          child: _buildCustomKeyButton(button, height: height),
        );
    }
  }

  /// 自定义按钮的 token 解析（`ck:<id-suffix>` → CustomKeyButton）
  CustomKeyButton? _buttonForToken(String token) {
    if (!CustomKeyRows.isCustomToken(token)) return null;
    final id = 'ck_${token.substring(3)}';
    for (final b in customButtons) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// 按标签文字长度计算自定义按钮宽度（44〜96px）
  double _labelWidth(String label) =>
      (label.length * 7.0 + 14.0).clamp(44.0, 96.0).toDouble();

  /// 自定义按钮：点击时先重置软修饰键状态再发送按键
  Widget _buildCustomKeyButton(CustomKeyButton button, {double height = 32}) {
    return CustomKeyButtonWidget(
      button: button,
      height: height,
      onKeyPressed: (key) {
        modifiers.clearAll();
        callbacks.onKeyPressed(key);
      },
      onSpecialKeyPressed: (key) {
        modifiers.clearAll();
        callbacks.onSpecialKeyPressed(key);
      },
      onEdit: (b) => onCustomButtonEdit?.call(b),
      hapticFeedback: callbacks.hapticFeedback,
    );
  }
}
