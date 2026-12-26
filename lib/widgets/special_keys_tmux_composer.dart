import 'package:flutter/services.dart';

/// tmux 键名的合成。
///
/// 负责软件修饰符前缀（按 S,C,M 顺序，BTab 特殊处理）、硬件修饰符检测
/// （读取 [HardwareKeyboard.instance]）以及 LogicalKeyboardKey→tmux 键的静态表。
/// 只有 [composeSpecial] / [composeLiteral] / [hwSpecialKeyMap] 是纯函数，
/// [applyHardwareModifiers] 依赖 flutter/services，无法单独测试。
class SpecialKeysTmuxComposer {
  const SpecialKeysTmuxComposer();

  /// 把特殊键名与软件修饰符合成（tmux 格式）。
  ///
  /// - 特殊情况：Shift+Tab → BTab（Back Tab）。
  /// - 修饰符按 S, C, M 顺序拼接（例：S-Enter, C-M-a）。
  /// - 没有修饰符时直接返回 [baseKey]。
  String composeSpecial(
    String baseKey, {
    required bool shift,
    required bool ctrl,
    required bool alt,
  }) {
    // 特殊情况：Shift+Tab → BTab (Back Tab)
    if (shift && baseKey == 'Tab') return 'BTab';

    // 组合修饰符（按 Shift, Ctrl, Alt 顺序）
    final modifiers = <String>[];
    if (shift) modifiers.add('S');
    if (ctrl) modifiers.add('C');
    if (alt) modifiers.add('M');

    // 以 tmux 格式应用修饰符
    if (modifiers.isEmpty) return baseKey;
    return '${modifiers.join('-')}-$baseKey';
  }

  /// 把字面键合成为 tmux 格式。
  ///
  /// 仅在有修饰符且按键为单字符时返回 tmux 键名（例：C-a），
  /// 其余情况（无修饰符或多字符）返回 null（按字面发送）。
  String? composeLiteral(
    String key, {
    required bool shift,
    required bool ctrl,
    required bool alt,
  }) {
    // 组合修饰符
    final modifiers = <String>[];
    if (shift) modifiers.add('S');
    if (ctrl) modifiers.add('C');
    if (alt) modifiers.add('M');

    // 有修饰符时以 tmux 格式发送
    if (modifiers.isNotEmpty && key.length == 1) {
      return '${modifiers.join('-')}-$key';
    }
    return null;
  }

  /// 检测外接键盘的修饰符并转换为 tmux 格式键名
  String applyHardwareModifiers(String baseKey) {
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isMeta = HardwareKeyboard.instance.isMetaPressed;

    // 特殊情况：Shift+Tab → BTab
    if (isShift && baseKey == 'Tab') return 'BTab';

    final mods = <String>[];
    if (isShift) mods.add('S');
    if (isCtrl) mods.add('C');
    if (isAlt) mods.add('M');
    if (isMeta) mods.add('M');
    if (mods.isEmpty) return baseKey;
    return '${mods.join('-')}-$baseKey';
  }

  /// 外接键盘 → tmux 键名映射
  static final Map<LogicalKeyboardKey, String> hwSpecialKeyMap =
      <LogicalKeyboardKey, String>{
        LogicalKeyboardKey.escape: 'Escape',
        LogicalKeyboardKey.tab: 'Tab',
        LogicalKeyboardKey.arrowUp: 'Up',
        LogicalKeyboardKey.arrowDown: 'Down',
        LogicalKeyboardKey.arrowLeft: 'Left',
        LogicalKeyboardKey.arrowRight: 'Right',
        LogicalKeyboardKey.home: 'Home',
        LogicalKeyboardKey.end: 'End',
        LogicalKeyboardKey.pageUp: 'PPage',
        LogicalKeyboardKey.pageDown: 'NPage',
        LogicalKeyboardKey.delete: 'DC',
        LogicalKeyboardKey.f1: 'F1',
        LogicalKeyboardKey.f2: 'F2',
        LogicalKeyboardKey.f3: 'F3',
        LogicalKeyboardKey.f4: 'F4',
        LogicalKeyboardKey.f5: 'F5',
        LogicalKeyboardKey.f6: 'F6',
        LogicalKeyboardKey.f7: 'F7',
        LogicalKeyboardKey.f8: 'F8',
        LogicalKeyboardKey.f9: 'F9',
        LogicalKeyboardKey.f10: 'F10',
        LogicalKeyboardKey.f11: 'F11',
        LogicalKeyboardKey.f12: 'F12',
      };
}
