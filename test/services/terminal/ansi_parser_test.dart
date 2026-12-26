import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AnsiParser', () {
    late AnsiParser parser;

    setUp(() {
      parser = AnsiParser(
        defaultForeground: const Color(0xFFD4D4D4),
        defaultBackground: const Color(0xFF1E1E1E),
      );
    });

    test('parse handles reverse video (ESC[7m)', () {
      const input = '\x1b[7mReversed\x1b[27mNormal';
      final segments = parser.parse(input);

      expect(segments.length, 2);
      expect(segments[0].text, 'Reversed');
      expect(segments[0].style.inverse, isTrue);
      expect(segments[1].text, 'Normal');
      expect(segments[1].style.inverse, isFalse);
    });

    test('toTextSpan swaps colors when inverse is true', () {
      // Setup style with explicit colors
      const input = '\x1b[31;42;7mReversed\x1b[0m'; // Red fg, Green bg, Inverse
      final segments = parser.parse(input);

      final textSpan = parser.toTextSpan(
        segments,
        fontSize: 14,
        fontFamily: 'HackGen Console',
      );

      // Expected: FG should be Green (originally BG), BG should be Red (originally FG)
      // Original: 31 (Red) -> 0xFFCD3131, 42 (Green) -> 0xFF0DBC79

      final span = textSpan.children![0] as TextSpan;
      // In toTextSpan:
      // fg = Red, bg = Green
      // inverse -> fg = Green, bg = Red

      expect(span.style!.color, const Color(0xFF0DBC79)); // Green
      expect(span.style!.backgroundColor, const Color(0xFFCD3131)); // Red
    });

    test('toTextSpan handles default colors with inverse', () {
      const input = '\x1b[7mReversed\x1b[0m';
      final segments = parser.parse(input);

      final textSpan = parser.toTextSpan(
        segments,
        fontSize: 14,
        fontFamily: 'HackGen Console',
      );

      final span = textSpan.children![0] as TextSpan;

      // Default FG: 0xFFD4D4D4
      // Default BG: 0xFF1E1E1E
      // Inverse -> FG: 0xFF1E1E1E, BG: 0xFFD4D4D4

      expect(span.style!.color, const Color(0xFF1E1E1E));
      expect(span.style!.backgroundColor, const Color(0xFFD4D4D4));
    });

    test(
      'toTextSpan sets backgroundColor even if it matches defaultBackground when inverse is true',
      () {
        // 30 is Black (0xFF000000), 7 is Inverse
        // Default BG is 0xFF1E1E1E. If we set FG to 0xFF1E1E1E and invert,
        // the new BG will be 0xFF1E1E1E which matches defaultBackground.

        parser = AnsiParser(
          defaultForeground: const Color(0xFF000000),
          defaultBackground: const Color(0xFF1E1E1E),
        );

        const input = '\x1b[7mInverse\x1b[0m';
        final segments = parser.parse(input);
        final textSpan = parser.toTextSpan(
          segments,
          fontSize: 14,
          fontFamily: 'HackGen Console',
        );

        final span = textSpan.children![0] as TextSpan;

        // Swapped: FG -> 0xFF1E1E1E, BG -> 0xFF000000
        expect(span.style!.backgroundColor, const Color(0xFF000000));

        // Test case where BG matches defaultBackground after swap
        // Original FG = defaultBackground, then Inverse
        final styleWithDefaultBGAsFG = const AnsiStyle(
          inverse: true,
        ).copyWith(foreground: const Color(0xFF1E1E1E));
        final segment = AnsiSegment('text', styleWithDefaultBGAsFG);
        final spanWithDefaultBG = parser.toTextSpan(
          [segment],
          fontSize: 14,
          fontFamily: 'HackGen Console',
        );

        final span2 = spanWithDefaultBG.children![0] as TextSpan;
        // fg (swapped) = defaultBackground (0xFF1E1E1E)
        // bg (swapped) = foreground (0xFF1E1E1E)
        // Since inverse is true, it should NOT be null.
        expect(span2.style!.backgroundColor, const Color(0xFF1E1E1E));
      },
    );

    test('parseLines handles reverse video correctly across lines', () {
      const input = '\x1b[7mLine1\nLine2\x1b[27m';
      final parsedLines = parser.parseLines(input);

      expect(parsedLines.length, 2);

      // Line 1
      expect(parsedLines[0].segments[0].text, 'Line1');
      expect(parsedLines[0].segments[0].style.inverse, isTrue);
      expect(parsedLines[0].endStyle.inverse, isTrue); // Should carry over

      // Line 2
      expect(parsedLines[1].segments[0].text, 'Line2');
      expect(parsedLines[1].segments[0].style.inverse, isTrue);
      expect(parsedLines[1].endStyle.inverse, isFalse);
    });

    test('parseLines normalizes CRLF to LF (PTY 传来的换行)', () {
      // PTY 的输出转换（ONLCR）混入 \r\n 时也不应被当作空行
      const input = 'line1\r\nline2\r\nline3';
      final parsedLines = parser.parseLines(input);

      expect(parsedLines.length, 3);
      expect(parsedLines[0].segments[0].text, 'line1');
      expect(parsedLines[1].segments[0].text, 'line2');
      expect(parsedLines[2].segments[0].text, 'line3');
    });

    test('parseLines strips lone CR (行末的 \\r)', () {
      const input = 'line1\rline2';
      final parsedLines = parser.parseLines(input);

      // \r 不视为换行而被去除，并作为 1 行解析
      expect(parsedLines.length, 1);
      expect(parsedLines[0].segments[0].text, 'line1line2');
    });

    test('handles inverse space (cursor representation)', () {
      const input = 'Prompt\x1b[7m \x1b[27m'; // ' ' is the cursor
      final segments = parser.parse(input);

      expect(segments.length, 2);
      expect(segments[1].text, ' ');
      expect(segments[1].style.inverse, isTrue);

      final textSpan = parser.toTextSpan(
        segments,
        fontSize: 14,
        fontFamily: 'HackGen Console',
      );

      final cursorSpan = textSpan.children![1] as TextSpan;
      // Should replace space with non-breaking space
      expect(cursorSpan.text, '\u00A0');

      expect(cursorSpan.style!.backgroundColor, isNotNull);
      // Default BG is 0xFF1E1E1E, Default FG is 0xFFD4D4D4
      // Swapped: BG should be 0xFFD4D4D4
      expect(cursorSpan.style!.backgroundColor, const Color(0xFFD4D4D4));
    });

    group('effectiveLineBackgroundColor', () {
      test('returns null for plain line (default background)', () {
        final lines = parser.parseLines('plain text');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('returns null when line ends with reset (trailing default)', () {
        // 青背景 44 = standardColors[4] = 0xFF2472C8
        // 因末尾重置（tmux 合成 \x1b[49m）使 endStyle=default，
        // 只绘制文本 span，空白处为 default（S4 型、用户认可规格）
        final lines = parser.parseLines('\x1b[44mCOLORED-TEXT\x1b[49m');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('returns endStyle background for empty line with SGR only', () {
        // 只有绿色背景 42、没有文本的空行
        final lines = parser.parseLines('\x1b[42m');
        expect(lines[0].segments, isEmpty);
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFF0DBC79),
        );
      });

      test('returns inverse-swapped foreground for inverse line', () {
        // 反显时有效背景 = 原前景（默认前景）
        final lines = parser.parseLines('\x1b[7mreversed');
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFFD4D4D4), // defaultForeground
        );
      });

      test(
        'returns null for trailing default text after color (endStyle semantics)',
        () {
          // 前半为红色背景、后半已重置 → 有效背景为 default → null
          // （从旧实现前提的“按最后一段”改为按 endStyle，明确语义）
          final lines = parser.parseLines('\x1b[41mRED\x1b[49m tail');
          expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
        },
      );

      // ==== C-001: 以 endStyle 为准 + 混合例外（fix-plan §4.1 / regression §4.1） ====

      test('S1 型: 中途开始上色 + 末尾重置为 null（空白为 default）', () {
        // PREFIX-DEFAULT \x1b[44m BLUE-TAIL\x1b[49m
        // 最后一段 " BLUE-TAIL" 末尾非空白 → endStyle=default → null
        final lines = parser.parseLines(
          'PREFIX-DEFAULT \x1b[44m BLUE-TAIL\x1b[49m',
        );
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('S3 型: 多色 + 末尾重置为 null（单元格级别由 span 绘制负责）', () {
        final lines = parser.parseLines('\x1b[41mRED\x1b[42mGREEN\x1b[49m');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('S4 型: 单色 + 末尾重置为 null（用户认可规格: 空白 default）', () {
        final lines = parser.parseLines('\x1b[42mALL-GREEN\x1b[49m');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('endStyle 残留颜色（末尾无重置）时一直涂到行末', () {
        // P4: 末尾无重置 → endStyle=blue → 全宽图层 blue
        final lines = parser.parseLines('\x1b[44mFULL-COLOR');
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFF2472C8),
        );
      });

      test('HYP-4 型: 中途默认 + 末尾无重置时 endStyle=该颜色', () {
        // P5: 中途的 "plain " 以 opaque span 涂成 default
        final lines = parser.parseLines('plain \x1b[44m tail');
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFF2472C8),
        );
      });

      test('R10 型: 末尾只有颜色 SGR、后面没有文本时 endStyle=该颜色', () {
        // P6: 'text \x1b[44m' → endStyle=blue。“text ”span 保持 opaque 与 default
        final lines = parser.parseLines('text \x1b[44m');
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFF2472C8),
        );
      });

      test('inverse + 重置为 null（空白的误涂被消除）', () {
        // P7: \x1b[7mrev\x1b[27m → endStyle=default → null
        final lines = parser.parseLines('\x1b[7mrev\x1b[27m');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });

      test('EV-LOG-006 型: 真实空格行（带背景的末尾空白）取最后一段的颜色', () {
        // P8: \x1b[44mCOLORED-TEXT + 100 个真实空格 + \x1b[49m → 全宽图层 blue
        // （保持 PR#98 的行末填色功能。真机上 span 末尾空白的背景不会被绘制）
        final lines = parser.parseLines(
          '\x1b[44mCOLORED-TEXT${' ' * 100}\x1b[49m',
        );
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFF2472C8),
        );
      });

      test('例外守卫: 带颜色 + 末尾 1 个真实空格 + 重置时取最后一段的颜色', () {
        // P9: PR#98 兼容锁定（旧实现同一条件的子集）
        final lines = parser.parseLines('\x1b[41mRED \x1b[49m');
        expect(
          parser.effectiveLineBackgroundColor(lines[0]),
          const Color(0xFFCD3131),
        );
      });

      test('例外不触发: 末尾为默认空格时例外不会误触发', () {
        // P10: 最后一段 " " 是默认背景 → 无例外 → endStyle=default → null
        final lines = parser.parseLines('\x1b[42mA \x1b[49m ');
        expect(parser.effectiveLineBackgroundColor(lines[0]), isNull);
      });
    });

    group('toTextSpan opaque background', () {
      test('default 背景段也会设为 opaque 并设置 backgroundColor', () {
        // opaque 化: 无色段从旧行为（null）改为 defaultBackground 的不透明填充
        final lines = parser.parseLines('plain');
        final span = parser.lineToTextSpan(
          lines[0],
          fontSize: 14,
          fontFamily: 'HackGen Console',
        );
        final child = span.children![0] as TextSpan;
        expect(child.style!.backgroundColor, const Color(0xFF1E1E1E));
      });
    });
  });
}
