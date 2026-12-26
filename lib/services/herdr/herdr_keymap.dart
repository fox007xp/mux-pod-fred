// inventory: HERDR-KEYMAP-000
/// tmux 键名 → herdr 发送路径的转换表（基于 T0 实测，Q-07）。
///
/// herdr 0.7.5 的 `send-keys` 只接受 F 键、基本键、方向键、C-c 这套最小词汇
/// （T0 实测 1-a: 21 种）。Home/End/PgUp/PgDn/Delete/Insert 以及 S-/C-/M- 修饰
/// 键全部会以 `invalid_key` 被拒绝，因此**被拒绝的键改用 `send-text`
/// 发送转义序列 / 控制字符**（`send-text` 原样透传二进制，
/// G4 实测）。由此不存在「无法发送的键」（Q-07）。
///
/// 发送路径的 3 类:
/// 1. **`send-keys` 接受的键**（F1-F12 / Enter / Tab / Space / Backspace /
///    BS / Escape / 方向键 / C-c）→ [HerdrKeyRoute.sendKeys]
/// 2. **`send-keys` 拒绝的键**（Home/End/PgUp/PgDn/Delete/Insert、修饰键）
///    → [HerdrKeyRoute.sendTextEscape]（xterm 转义序列）
/// 3. **控制字符**（`C-<letter>`、C-@ 等）→ [HerdrKeyRoute.sendTextControl]
library;

import '../backend/domain/pane_writer.dart';

// inventory: HERDR-KEYMAP-001
/// 把 tmux 键名转换为 herdr 发送路径的 O(1) 表 + 修饰键合成。
class PaneKeyMap {
  const PaneKeyMap._();

  /// `send-keys` 接受的键名（T0 实测 1-a: 21 种 + 小写别名）。
  ///
  /// `BSpace` 是 tmux 侧的键名，先规范化为 herdr 接受的 `Backspace`
  /// 再发送（在 mapSpecialKey 内转换）。
  static const Set<String> _sendKeysAccepted = {
    'F1',
    'F2',
    'F3',
    'F4',
    'F5',
    'F6',
    'F7',
    'F8',
    'F9',
    'F10',
    'F11',
    'F12',
    'Enter',
    'Tab',
    'Space',
    'Backspace',
    'BS',
    'BSpace',
    'Escape',
    'Up',
    'Down',
    'Left',
    'Right',
    'C-c',
    'c-c',
  };

  /// 无修饰的拒绝键 → send-text 转义序列（T0 实测②）。
  static const Map<String, String> _escapeSequences = {
    'Home': '\x1b[H',
    'End': '\x1b[F',
    'PPage': '\x1b[5~',
    'NPage': '\x1b[6~',
    'DC': '\x1b[3~',
    'Insert': '\x1b[2~',
    'BTab': '\x1b[Z',
  };

  /// 修饰键的 xterm CSI 参数编号（S=2 / M=3 / C=5，合成时相加）。
  static const Map<String, int> _modifierCodes = {
    'S': 2,
    'M': 3,
    'S-M': 4,
    'C': 5,
    'S-C': 6,
    'C-M': 7,
    'S-C-M': 8,
  };

  /// 方向键的 CSI 结束字符。
  static const Map<String, String> _arrowFinal = {
    'Up': 'A',
    'Down': 'B',
    'Right': 'C',
    'Left': 'D',
  };

  /// 编辑类键的 CSI 参数。
  static const Map<String, int> _navParams = {
    'PPage': 5,
    'NPage': 6,
    'DC': 3,
    'Insert': 2,
  };

  /// F1-F4 的 SS3/CSI 结束字符。
  static const Map<String, String> _functionLetters = {
    'F1': 'P',
    'F2': 'Q',
    'F3': 'R',
    'F4': 'S',
  };

  /// F5-F12 的 CSI 参数。
  static const Map<String, int> _functionParams = {
    'F5': 15,
    'F6': 17,
    'F7': 18,
    'F8': 19,
    'F9': 20,
    'F10': 21,
    'F11': 23,
    'F12': 24,
  };

  /// C-<特殊字符> 的控制字节（T0 实测③: 与 C-d=0x04 / C-x=0x18 等同类）。
  static const Map<String, int> _specialControlBytes = {
    '@': 0x00,
    'Space': 0x00, // C-Space = NUL = C-@
    '[': 0x1b,
    r'\': 0x1c,
    ']': 0x1d,
    '^': 0x1e,
    '_': 0x1f,
    '?': 0x7f,
  };

  /// 拒绝键的替代拼写（T0 实测 1-b: `PgUp PgDn Prior Next Del Ins` 等
  /// 也全部被拒绝）规范化为 App 使用的 tmux 键名。
  static const Map<String, String> _aliasBase = {
    'PageUp': 'PPage',
    'PageDown': 'NPage',
    'PgUp': 'PPage',
    'PgDn': 'NPage',
    'Prior': 'PPage',
    'Next': 'NPage',
    'Delete': 'DC',
    'Del': 'DC',
    'Ins': 'Insert',
  };

  // inventory: HERDR-KEYMAP-002
  /// 把 tmux 键名转换为发送路径。
  ///
  /// **所有键都会返回发送路径**（不存在「无法发送的键」，Q-07）。未知的
  /// 键名按 best-effort 走 `send-keys`，万一返回 `invalid_key`
  /// 才由 UI 做防御性提示（R9）。
  static HerdrKeyRoute mapSpecialKey(String tmuxKey) {
    // ① 接受的键 → send-keys（BSpace 规范化为 herdr 接受的 Backspace）。
    if (_sendKeysAccepted.contains(tmuxKey)) {
      final keyName = tmuxKey == 'BSpace' ? 'Backspace' : tmuxKey;
      return HerdrKeyRoute.sendKeys(keyName);
    }

    // 分离修饰符（App 按 S → C → M 的顺序生成）。
    final modMatch = RegExp(r'^(S-)?(C-)?(M-)?(.*)$').firstMatch(tmuxKey);
    final s = modMatch!.group(1) != null;
    final c = modMatch.group(2) != null;
    final m = modMatch.group(3) != null;
    final rawBase = modMatch.group(4)!;
    final base = _aliasBase[rawBase] ?? rawBase;

    // ③ 控制字符: C-<letter>（C-c 已在①处理，不会走到这里）。
    if (c && !m && !s && _isLetter(base)) {
      final byte = base.toLowerCase().codeUnitAt(0) & 0x1f;
      return HerdrKeyRoute.sendTextControl(byte);
    }

    // ③ 控制字符: C-@ / C-Space / C-[ / C-\ / C-] / C-^ / C-_ / C-?。
    if (c && !m && !s) {
      final special = _specialControlBytes[base];
      if (special != null) {
        return HerdrKeyRoute.sendTextControl(special);
      }
    }

    // ② 修饰键 → send-text 转义（xterm `;mod` 合成）。
    if (s || c || m) {
      return HerdrKeyRoute.sendTextEscape(_modifiedSequence(base, s, c, m));
    }

    // ② 无修饰的拒绝键 → send-text 转义。
    final escape = _escapeSequences[base];
    if (escape != null) {
      return HerdrKeyRoute.sendTextEscape(escape);
    }

    // 未知键的 best-effort（防御性 invalid_key 路径，通常不会走到）。
    return HerdrKeyRoute.sendKeys(tmuxKey);
  }

  /// 合成带修饰键的 xterm 转义序列。
  static String _modifiedSequence(String base, bool s, bool c, bool m) {
    final mod = _modifierCodes[_modifierKey(s, c, m)] ?? 1;

    // 方向键: `\x1b[1;<mod>A` 等。
    final arrow = _arrowFinal[base];
    if (arrow != null) {
      return '\x1b[1;$mod$arrow';
    }

    // Home / End。
    if (base == 'Home') {
      return '\x1b[1;$mod'
          'H';
    }
    if (base == 'End') {
      return '\x1b[1;$mod'
          'F';
    }

    // PgUp / PgDn / Delete / Insert: `\x1b[<param>;<mod>~`。
    final navParam = _navParams[base];
    if (navParam != null) {
      return '\x1b[$navParam;$mod~';
    }

    // 功能键。
    if (base.startsWith('F')) {
      final letter = _functionLetters[base];
      if (letter != null) return '\x1b[1;$mod$letter';
      final param = _functionParams[base];
      if (param != null) return '\x1b[$param;$mod~';
    }

    // S-Tab 是 CSI Z（反向 Tab，通用解释的格式）。
    if (base == 'Tab' && s && !c && !m) {
      return '\x1b[Z';
    }

    // Enter / Tab / Space / Backspace: xterm `\x1b[27;<mod>;<char>~`。
    final xtermParam = {
      'Enter': 13,
      'Tab': 9,
      'Space': 32,
      'Backspace': 8,
      'BSpace': 8,
      'BS': 8,
    }[base];
    if (xtermParam != null) {
      return '\x1b[27;$mod;$xtermParam~';
    }

    // 字符键: S- 转大写 / C- 转控制字符 / M- 前置 ESC。
    if (base.length == 1) {
      var ch = base;
      if (s) ch = ch.toUpperCase();
      if (c) ch = String.fromCharCode(ch.codeUnitAt(0) & 0x1f);
      return m ? '\x1b$ch' : ch;
    }

    // 未知基键的 best-effort（通常不会走到）。
    return _escapeSequences[base] ?? '\x1b[$base';
  }

  /// 修饰符的合成键（"S-C-M" 等）。
  static String _modifierKey(bool s, bool c, bool m) {
    final parts = <String>[];
    if (s) parts.add('S');
    if (c) parts.add('C');
    if (m) parts.add('M');
    return parts.join('-');
  }

  static bool _isLetter(String value) => RegExp(r'^[A-Za-z]$').hasMatch(value);
}
