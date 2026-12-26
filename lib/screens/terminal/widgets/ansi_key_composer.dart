/// 由按键事件合成转义序列 / tmux 键名的纯函数集合
/// （P3-2）。
///
/// 全部为 static，不持有实例状态。修饰键状态由调用方
/// （[.AnsiKeyInputEngine]）通过参数传入，**消费**（`_getModifiedTmuxKey` 的
/// 重置）在引擎侧复现。
class AnsiKeyComposer {
  /// 是否为单个 ASCII 可打印字符 (0x20-0x7E)
  static bool isAsciiPrintable(String s) {
    if (s.length != 1) return false;
    final c = s.codeUnitAt(0);
    return c >= 0x20 && c <= 0x7e;
  }

  /// 当 event.character 为非 ASCII（系统合成字符）时，从 logicalKey
  /// 推导出 ASCII 字符。
  ///
  /// Flutter 3.44.9 的 keyLabel 在标准可打印键上
  /// `String.fromCharCode(keyId).toUpperCase()`（keyboard_key.g.dart:111-115,
  /// keyId < 2^32）。保证 keyO=0x6f→'O' / comma=0x2c→',' / digit1=0x31→'1'。
  /// 例外（'Intl Yen' 等多字符名、空、非 ASCII 标签键 'Ù' 等）
  /// 视为无法推导，返回 null，调用方维持原有行为（使用 character）(R3)。
  ///
  /// [keyLabel] 即 `event.logicalKey.keyLabel`。[shiftPressed] 为调用方的
  /// Shift 状态（可由测试注入）。仅当为字母 (A-Z) 且未按 Shift 时
  /// 转成小写 (R1：区分 M-o 与 M-O)。
  static String? deriveBaseChar(String keyLabel, {bool shiftPressed = false}) {
    if (!isAsciiPrintable(keyLabel)) {
      return null; // 仅 length==1 且为 ASCII 可打印字符
    }
    var code = keyLabel.codeUnitAt(0);
    // keyLabel 始终是大写。仅在未按 Shift 的字母上转小写 (R1：区分 M-o 与 M-O)
    if (!shiftPressed && code >= 0x41 && code <= 0x5a) {
      code += 0x20;
    }
    return String.fromCharCode(code);
  }

  /// 获取方向键的序列
  static String arrowSequence(
    String code, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    if (shiftPressed) {
      return '\x1b[1;2$code';
    } else if (ctrlPressed) {
      return '\x1b[1;5$code';
    } else if (altPressed) {
      return '\x1b[1;3$code';
    }
    return '\x1b[$code';
  }

  /// 获取方向键的 tmux 形式键名
  static String arrowTmuxKey(
    String direction, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    if (shiftPressed) {
      return 'S-$direction';
    } else if (ctrlPressed) {
      return 'C-$direction';
    } else if (altPressed) {
      return 'M-$direction';
    }
    return direction;
  }

  /// 获取带修饰键的 tmux 键名（通用：Home/End/PPage/NPage/DC 等）。
  ///
  /// 返回在 `name` 前置修饰键后的键名。旧实现「消费（重置）修饰键标志」
  /// 的语义，改为由调用方（引擎）根据返回值的 `modifierUsed`
  /// 把对应标志置为 false（复现 Consume 顺序）。
  static ({String name, String modifierUsed}) modifiedTmuxKey(
    String baseKey, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    if (shiftPressed) {
      return (name: 'S-$baseKey', modifierUsed: 'shift');
    } else if (ctrlPressed) {
      return (name: 'C-$baseKey', modifierUsed: 'ctrl');
    } else if (altPressed) {
      return (name: 'M-$baseKey', modifierUsed: 'alt');
    }
    return (name: baseKey, modifierUsed: '');
  }

  /// 带修饰键的 CSI 序列：末字符型（Home: \x1b[H, End: \x1b[F）
  /// 有修饰键: \x1b[1;{mod}{finalChar}
  static String finalCharSequence(
    String finalChar, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    final mod = shiftPressed
        ? 2
        : ctrlPressed
        ? 5
        : altPressed
        ? 3
        : 0;
    if (mod == 0) return '\x1b[$finalChar';
    return '\x1b[1;$mod$finalChar';
  }

  /// 带修饰键的 CSI 序列：参数型（PageUp: \x1b[5~, Delete: \x1b[3~）
  /// 有修饰键: \x1b[{param};{mod}~
  static String paramSequence(
    int param,
    String suffix, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    final mod = shiftPressed
        ? 2
        : ctrlPressed
        ? 5
        : altPressed
        ? 3
        : 0;
    if (mod == 0) return '\x1b[$param$suffix';
    return '\x1b[$param;$mod$suffix';
  }

  /// F1-F4 用序列（SS3 形式，有修饰键时转成 CSI 形式）
  /// F1=P, F2=Q, F3=R, F4=S
  /// 无修饰键: \x1bO{code}, 有修饰键: \x1b[1;{mod}{code}
  static String fKeySequence(
    String code, {
    required bool shiftPressed,
    required bool ctrlPressed,
    required bool altPressed,
  }) {
    final mod = shiftPressed
        ? 2
        : ctrlPressed
        ? 5
        : altPressed
        ? 3
        : 0;
    if (mod == 0) return '\x1bO$code';
    return '\x1b[1;$mod$code';
  }
}
