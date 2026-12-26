import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

/// Issue #116 修复（Alt/Meta + 非 ASCII 合成字符时从 logicalKey
/// 推导 ASCII 字符）的核心逻辑单元测试。
///
/// 对象：AnsiTextViewState.isAsciiPrintable / AnsiTextViewState.deriveBaseChar
/// （通过 @visibleForTesting 公开。锁定本次修复引入的行为，
/// 确保今后改动附近代码时不破坏该契约）。
void main() {
  group('isAsciiPrintable (0x20-0x7E 单字符判定)', () {
    test('空字符串返回 false', () {
      expect(AnsiTextViewState.isAsciiPrintable(''), isFalse);
    });

    test('2 个及以上字符返回 false', () {
      expect(AnsiTextViewState.isAsciiPrintable('ab'), isFalse);
      expect(AnsiTextViewState.isAsciiPrintable('Intl Yen'), isFalse);
    });

    test('边界：0x20 (SPC) 和 0x7E (~) 返回 true', () {
      expect(AnsiTextViewState.isAsciiPrintable(' '), isTrue);
      expect(AnsiTextViewState.isAsciiPrintable('~'), isTrue);
    });

    test('边界外：0x1F、0x7F 返回 false', () {
      expect(AnsiTextViewState.isAsciiPrintable('\x1f'), isFalse);
      expect(AnsiTextViewState.isAsciiPrintable('\x7f'), isFalse);
    });

    test('非 ASCII 拉丁字母 (ø U+00F8) 返回 false', () {
      expect(AnsiTextViewState.isAsciiPrintable('ø'), isFalse);
    });

    test('ASCII 可打印字符返回 true（代表性样例）', () {
      for (final s in ['A', 'z', '0', '9', ',', '.', '/', ';', '[', '-']) {
        expect(AnsiTextViewState.isAsciiPrintable(s), isTrue, reason: s);
      }
    });

    test('代理对（emoji，length==2）返回 false', () {
      expect(AnsiTextViewState.isAsciiPrintable('😀'), isFalse);
    });
  });

  group('deriveBaseChar（从 keyLabel 推导 ASCII 字符）', () {
    group('字母（无 Shift 时转小写 R1）', () {
      test("keyO ('O') → o（无 Shift）", () {
        expect(AnsiTextViewState().deriveBaseChar('O'), 'o');
      });

      test("keyO ('O') → O（有 Shift）", () {
        expect(
          AnsiTextViewState().deriveBaseChar('O', shiftPressed: true),
          'O',
        );
      });

      test("覆盖 keyA~keyZ（'A'~'Z'）全部 26 个字母（无 Shift → 小写）", () {
        for (final key in [
          LogicalKeyboardKey.keyA,
          LogicalKeyboardKey.keyB,
          LogicalKeyboardKey.keyC,
          LogicalKeyboardKey.keyD,
          LogicalKeyboardKey.keyE,
          LogicalKeyboardKey.keyF,
          LogicalKeyboardKey.keyG,
          LogicalKeyboardKey.keyH,
          LogicalKeyboardKey.keyI,
          LogicalKeyboardKey.keyJ,
          LogicalKeyboardKey.keyK,
          LogicalKeyboardKey.keyL,
          LogicalKeyboardKey.keyM,
          LogicalKeyboardKey.keyN,
          LogicalKeyboardKey.keyO,
          LogicalKeyboardKey.keyP,
          LogicalKeyboardKey.keyQ,
          LogicalKeyboardKey.keyR,
          LogicalKeyboardKey.keyS,
          LogicalKeyboardKey.keyT,
          LogicalKeyboardKey.keyU,
          LogicalKeyboardKey.keyV,
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.keyX,
          LogicalKeyboardKey.keyY,
          LogicalKeyboardKey.keyZ,
        ]) {
          final expected = key.keyLabel.toLowerCase();
          expect(
            AnsiTextViewState().deriveBaseChar(key.keyLabel),
            expected,
            reason: 'key=${key.keyLabel}',
          );
        }
      });

      test("keyA / keyZ（有 Shift → 保持大写）", () {
        expect(
          AnsiTextViewState().deriveBaseChar('A', shiftPressed: true),
          'A',
        );
        expect(
          AnsiTextViewState().deriveBaseChar('Z', shiftPressed: true),
          'Z',
        );
      });
    });

    group('数字（0-9）', () {
      test("'0'~'9' → 同一字符（有无 Shift 均不变）", () {
        for (final c in ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9']) {
          expect(AnsiTextViewState().deriveBaseChar(c), c, reason: 'label=$c');
          expect(
            AnsiTextViewState().deriveBaseChar(c, shiftPressed: true),
            c,
            reason: 'label=$c (with shift)',
          );
        }
      });
    });

    group('記号', () {
      test('主要記号 → 同一 ASCII 記号', () {
        for (final c in [
          ',',
          '.',
          '/',
          ';',
          '-',
          '=',
          '`',
          '[',
          ']',
          '\\',
          "'",
        ]) {
          expect(AnsiTextViewState().deriveBaseChar(c), c, reason: 'label=$c');
        }
      });

      test("Space (' ') → SPC", () {
        expect(AnsiTextViewState().deriveBaseChar(' '), ' ');
      });
    });

    group('无法推导的键返回 null（回退原有行为 R3）', () {
      test("keyLabel 为多字符（'Intl Yen' 类似 JIS ¥ 键）时返回 null", () {
        expect(AnsiTextViewState().deriveBaseChar('Intl Yen'), isNull);
      });

      test('keyLabel 为空字符串时返回 null', () {
        expect(AnsiTextViewState().deriveBaseChar(''), isNull);
      });

      test("keyLabel 为非 ASCII（'Ù'）时返回 null", () {
        expect(AnsiTextViewState().deriveBaseChar('Ù'), isNull);
      });

      test('keyLabel 为控制字符（0x00-0x1F）时返回 null', () {
        expect(AnsiTextViewState().deriveBaseChar('\x01'), isNull);
        expect(AnsiTextViewState().deriveBaseChar('\x1f'), isNull);
      });

      test('keyLabel 为 0x7F（DEL）时返回 null', () {
        expect(AnsiTextViewState().deriveBaseChar('\x7f'), isNull);
      });
    });
  });
}
