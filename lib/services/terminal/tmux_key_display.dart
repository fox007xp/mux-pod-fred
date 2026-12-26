/// 按键浮层的分类
enum KeyOverlayCategory {
  /// 修饰键组合：Ctrl+x、Alt+x、Shift+x
  modifier,

  /// 独立特殊按键：ESC、TAB、ENTER、S-Enter、BSpace、BTab
  special,

  /// 方向键：Up、Down、Left、Right
  arrow,

  /// 快捷键：/、-、1、2、3、4
  shortcut,
}

/// 按键浮层的显示位置
enum KeyOverlayPosition {
  /// 位于特殊键盘（SpecialKeysBar）正上方
  aboveKeyboard,

  /// 终端显示区域的正中央
  center,

  /// 位于面包屑导航标题栏正下方
  belowHeader,
}

/// 将 tmux send-keys 格式的键名转换为人类可读文本的工具函数
class TmuxKeyDisplay {
  static const _specialKeys = {
    'Escape',
    'Tab',
    'Enter',
    'BSpace',
    'BTab',
    'S-Enter',
  };

  static const _arrowKeys = {'Up', 'Down', 'Left', 'Right'};

  static const _shortcutKeys = {'/', '-', '1', '2', '3', '4'};

  static const _displayMap = {
    'Escape': 'ESC',
    'Tab': 'TAB',
    'Enter': 'ENTER',
    'S-Enter': 'Shift+Enter',
    'BSpace': 'BS',
    'BTab': 'Shift+TAB',
    'Up': '↑',
    'Down': '↓',
    'Left': '←',
    'Right': '→',
  };

  static final _modifierPattern = RegExp(r'^([CMS]-)+');

  /// 根据 tmux 键名判断浮层分类
  ///
  /// 没有符合条件的目标时返回 null
  static KeyOverlayCategory? categoryOf(String tmuxKey) {
    if (_specialKeys.contains(tmuxKey)) return KeyOverlayCategory.special;
    if (_arrowKeys.contains(tmuxKey)) return KeyOverlayCategory.arrow;
    if (_shortcutKeys.contains(tmuxKey)) return KeyOverlayCategory.shortcut;
    if (_modifierPattern.hasMatch(tmuxKey)) return KeyOverlayCategory.modifier;
    return null;
  }

  /// 判断字面按键是否属于快捷键
  static bool isShortcutKey(String key) => _shortcutKeys.contains(key);

  /// 将 tmux 格式的键名转换为可读文本
  static String displayText(String tmuxKey) {
    // 固定按键映射表
    final mapped = _displayMap[tmuxKey];
    if (mapped != null) return mapped;

    // 修饰键格式：C-c → Ctrl+C，M-x → Alt+X，S-a → Shift+A
    final match = _modifierPattern.firstMatch(tmuxKey);
    if (match != null) {
      final prefix = match.group(0)!;
      final baseKey = tmuxKey.substring(prefix.length);
      final parts = <String>[];
      if (prefix.contains('C-')) parts.add('Ctrl');
      if (prefix.contains('M-')) parts.add('Alt');
      if (prefix.contains('S-')) parts.add('Shift');
      final displayBase = _displayMap[baseKey] ?? baseKey.toUpperCase();
      parts.add(displayBase);
      return parts.join('+');
    }

    // 原样返回（如 /、-、1-4 等字面按键）
    return tmuxKey;
  }
}
