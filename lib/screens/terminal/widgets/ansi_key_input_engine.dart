import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ansi_key_composer.dart';
import 'ansi_terminal_model.dart';

/// 按键事件处理的状态机（P3-2）。
///
/// 4 个修饰键状态（Ctrl / Alt / Shift / Meta）的唯一所有者。
/// KeyDown/KeyRepeat 时加工按键输入，KeyUp 时解除修饰键。
/// 特殊键分支（Esc/Enter/Tab/方向键/F1-F12 …）与 Consume 顺序（Shift→Ctrl→Alt）
/// 与原有的 `AnsiTextViewState._handleKeyEvent` 相同。
///
/// 运行时属性（[onKeyInput] 回调）不做缓存，
/// 由 [handleKeyEvent] 每次调用的参数传入（实时引用、P2 critique §1.1）。
class AnsiKeyInputEngine {
  bool _ctrlPressed = false;
  bool _altPressed = false;
  bool _shiftPressed = false;
  bool _metaPressed = false;

  bool get ctrlPressed => _ctrlPressed;
  bool get altPressed => _altPressed;
  bool get shiftPressed => _shiftPressed;

  /// Ctrl 开关（供外部控制）
  void toggleCtrl() {
    _ctrlPressed = !_ctrlPressed;
  }

  /// Alt 开关（供外部控制）
  void toggleAlt() {
    _altPressed = !_altPressed;
  }

  /// Shift 开关（供外部控制）
  void toggleShift() {
    _shiftPressed = !_shiftPressed;
  }

  /// 重置修饰键（Ctrl/Alt/Shift）（Meta 仅用于切换，不在重置范围，沿用原有行为）
  void resetModifiers() {
    _ctrlPressed = false;
    _altPressed = false;
    _shiftPressed = false;
  }

  /// 处理按键事件。
  ///
  /// [node] 是为兼容 Focus 的 onKeyEvent 签名而保留的参数（未使用）。
  /// [onKeyInput] 为 null 期间不发送任何内容并返回 ignored（沿用原有行为）。
  KeyEventResult handleKeyEvent(
    FocusNode node,
    KeyEvent event, {
    required void Function(KeyInputEvent)? onKeyInput,
  }) {
    if (onKeyInput == null) return KeyEventResult.ignored;

    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final key = event.logicalKey;

      // 更新修饰键状态
      if (key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight) {
        _ctrlPressed = true;
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight) {
        _altPressed = true;
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.shiftLeft ||
          key == LogicalKeyboardKey.shiftRight) {
        _shiftPressed = true;
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight) {
        _metaPressed = true;
        return KeyEventResult.handled;
      }

      // 特殊键处理
      String? data;
      bool isSpecialKey = false;
      String? tmuxKeyName;

      if (key == LogicalKeyboardKey.escape) {
        data = '\x1b';
        isSpecialKey = true;
        tmuxKeyName = 'Escape';
      } else if (key == LogicalKeyboardKey.enter) {
        // Shift+Enter 时用另一个键名发送
        if (_shiftPressed) {
          data = '\x1b[27;2;13~'; // xterm拡張: Shift+Enter
          isSpecialKey = true;
          tmuxKeyName = 'S-Enter';
          _shiftPressed = false;
        } else {
          data = '\r';
          isSpecialKey = true;
          tmuxKeyName = 'Enter';
        }
      } else if (key == LogicalKeyboardKey.backspace) {
        data = '\x7f';
        isSpecialKey = true;
        tmuxKeyName = 'BSpace';
      } else if (key == LogicalKeyboardKey.delete) {
        data = _paramSequence(3, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('DC');
      } else if (key == LogicalKeyboardKey.tab) {
        if (_shiftPressed) {
          data = '\x1b[Z';
          tmuxKeyName = 'BTab';
          _shiftPressed = false;
        } else {
          data = '\t';
          tmuxKeyName = 'Tab';
        }
        isSpecialKey = true;
      } else if (key == LogicalKeyboardKey.arrowUp) {
        data = _arrowSequence('A');
        isSpecialKey = true;
        tmuxKeyName = _arrowTmuxKey('Up');
      } else if (key == LogicalKeyboardKey.arrowDown) {
        data = _arrowSequence('B');
        isSpecialKey = true;
        tmuxKeyName = _arrowTmuxKey('Down');
      } else if (key == LogicalKeyboardKey.arrowRight) {
        data = _arrowSequence('C');
        isSpecialKey = true;
        tmuxKeyName = _arrowTmuxKey('Right');
      } else if (key == LogicalKeyboardKey.arrowLeft) {
        data = _arrowSequence('D');
        isSpecialKey = true;
        tmuxKeyName = _arrowTmuxKey('Left');
      } else if (key == LogicalKeyboardKey.home) {
        data = _finalCharSequence('H');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('Home');
      } else if (key == LogicalKeyboardKey.end) {
        data = _finalCharSequence('F');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('End');
      } else if (key == LogicalKeyboardKey.pageUp) {
        data = _paramSequence(5, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('PPage');
      } else if (key == LogicalKeyboardKey.pageDown) {
        data = _paramSequence(6, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('NPage');
      } else if (key == LogicalKeyboardKey.f1) {
        data = _fKeySequence('P');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F1');
      } else if (key == LogicalKeyboardKey.f2) {
        data = _fKeySequence('Q');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F2');
      } else if (key == LogicalKeyboardKey.f3) {
        data = _fKeySequence('R');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F3');
      } else if (key == LogicalKeyboardKey.f4) {
        data = _fKeySequence('S');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F4');
      } else if (key == LogicalKeyboardKey.f5) {
        data = _paramSequence(15, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F5');
      } else if (key == LogicalKeyboardKey.f6) {
        data = _paramSequence(17, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F6');
      } else if (key == LogicalKeyboardKey.f7) {
        data = _paramSequence(18, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F7');
      } else if (key == LogicalKeyboardKey.f8) {
        data = _paramSequence(19, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F8');
      } else if (key == LogicalKeyboardKey.f9) {
        data = _paramSequence(20, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F9');
      } else if (key == LogicalKeyboardKey.f10) {
        data = _paramSequence(21, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F10');
      } else if (key == LogicalKeyboardKey.f11) {
        data = _paramSequence(23, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F11');
      } else if (key == LogicalKeyboardKey.f12) {
        data = _paramSequence(24, '~');
        isSpecialKey = true;
        tmuxKeyName = _modifiedTmuxKey('F12');
      } else if (event.character != null && event.character!.isNotEmpty) {
        // 通常文字
        data = event.character!;

        // 按下 Alt/Meta(Cmd) 时：OS 合成的非 ASCII 字符
        // （例：iPadOS 的 Option+O → 'ø' U+00F8）若直接使用，会变成 ESC+ø (1b c3 b8)，
        // 不会被远端解释为 Meta 键（ESC+o）（Issue #116）。
        // 从 logicalKey 推导 ASCII 字符。属于 ASCII 字符时仍按原有方式
        // 使用 character（Linux/Windows/普通按键行为不变）。
        if ((_altPressed || _metaPressed) &&
            !AnsiKeyComposer.isAsciiPrintable(data)) {
          final derived = AnsiKeyComposer.deriveBaseChar(
            event.logicalKey.keyLabel,
            shiftPressed: _shiftPressed,
          );
          if (derived != null) {
            data = derived;
          }
        }

        // 处理 Ctrl+字符
        if (_ctrlPressed && data.length == 1) {
          final code = data.codeUnitAt(0);
          if ((code >= 0x61 && code <= 0x7a) ||
              (code >= 0x41 && code <= 0x5a)) {
            data = String.fromCharCode(code & 0x1f);
          }
        }

        // 处理 Alt+字符
        if (_altPressed) {
          data = '\x1b$data';
        }

        // 处理 Meta(Cmd)+字符（xterm 的 ESC 前缀，用户需求）
        if (_metaPressed) {
          data = '\x1b$data';
        }
      }

      if (data != null) {
        onKeyInput(
          KeyInputEvent(
            data: data,
            isSpecialKey: isSpecialKey,
            tmuxKeyName: tmuxKeyName,
          ),
        );
        return KeyEventResult.handled;
      }
    } else if (event is KeyUpEvent) {
      final key = event.logicalKey;

      // 解除修饰键
      if (key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight) {
        _ctrlPressed = false;
      } else if (key == LogicalKeyboardKey.altLeft ||
          key == LogicalKeyboardKey.altRight) {
        _altPressed = false;
      } else if (key == LogicalKeyboardKey.shiftLeft ||
          key == LogicalKeyboardKey.shiftRight) {
        _shiftPressed = false;
      } else if (key == LogicalKeyboardKey.metaLeft ||
          key == LogicalKeyboardKey.metaRight) {
        _metaPressed = false;
      }
    }

    return KeyEventResult.ignored;
  }

  // === 序列合成（委托给 AnsiKeyComposer 的辅助方法） ===

  String _arrowSequence(String code) {
    return AnsiKeyComposer.arrowSequence(
      code,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
  }

  String _arrowTmuxKey(String direction) {
    return AnsiKeyComposer.arrowTmuxKey(
      direction,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
  }

  /// 获取带修饰符的 tmux 键名（通用），并消费掉用过的修饰符标志。
  String _modifiedTmuxKey(String baseKey) {
    final result = AnsiKeyComposer.modifiedTmuxKey(
      baseKey,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
    switch (result.modifierUsed) {
      case 'shift':
        _shiftPressed = false;
      case 'ctrl':
        _ctrlPressed = false;
      case 'alt':
        _altPressed = false;
    }
    return result.name;
  }

  String _finalCharSequence(String finalChar) {
    return AnsiKeyComposer.finalCharSequence(
      finalChar,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
  }

  String _paramSequence(int param, String suffix) {
    return AnsiKeyComposer.paramSequence(
      param,
      suffix,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
  }

  String _fKeySequence(String code) {
    return AnsiKeyComposer.fKeySequence(
      code,
      shiftPressed: _shiftPressed,
      ctrlPressed: _ctrlPressed,
      altPressed: _altPressed,
    );
  }
}
