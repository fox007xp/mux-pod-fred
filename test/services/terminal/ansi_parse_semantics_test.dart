import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';

/// 职责重构（refactor-p1）新增约定的测试。
///
/// ① [AnsiParser.parse] 与 [AnsiParser.parseLines] 路径分离的语义
///   （parse = 不做归一化的全输入扫描，parseLines = CRLF/CR 归一化 + 按行分割）
/// ② 行解析缓存：对同一行再次 parseLines 返回的 ParsedLine
///   [identical]（span 缓存的前提）
/// ③ span 缓存：对同一 ParsedLine 第二次调用 lineToTextSpan 返回
///   同一 [TextSpan] 实例
/// ④ 外观委托的 assert：非 LineParser 生成的 ParsedLine
///   抛出 AssertionError（及早发现违约调用）
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AnsiParser newParser() => AnsiParser(
    defaultForeground: const Color(0xFFD4D4D4),
    defaultBackground: const Color(0xFF1E1E1E),
  );

  group('路径分离：parse（不归一化）与 parseLines（归一化）', () {
    test('parse 不把单独的 CR 归一化而是保留在文本中', () {
      final parser = newParser();
      // 单独 CR 在 parseLines 中会被去掉，但在 parse 中保留在文本里
      final segments = parser.parse('line1\rline2');
      expect(segments.length, 1);
      expect(segments[0].text, 'line1\rline2');
    });

    test('parse 不把 CRLF 归一化而是保留在文本中', () {
      final parser = newParser();
      final segments = parser.parse('a\r\nb');
      expect(segments.length, 1);
      expect(segments[0].text, 'a\r\nb');
    });

    test('即使混有换行，parse 也不切分而是按单一数据流扫描', () {
      final parser = newParser();
      // SGR 会被解析，而 CR/LF 都作为文本的一部分保留
      final segments = parser.parse('a\nb\rc\r\nd\x1b[31mRED');
      expect(segments.length, 2);
      expect(segments[0].text, 'a\nb\rc\r\nd');
      expect(segments[0].style, AnsiStyle.defaultStyle);
      expect(segments[1].text, 'RED');
      expect(segments[1].style.foreground, const Color(0xFFCD3131));
    });

    test('parseLines 把 CRLF 归一化为 LF 并按行切分', () {
      final parser = newParser();
      final lines = parser.parseLines('a\r\nb\r\nc');
      expect(lines.length, 3);
      expect(lines[0].segments.single.text, 'a');
      expect(lines[1].segments.single.text, 'b');
      expect(lines[2].segments.single.text, 'c');
    });

    test('parseLines 去掉单独的 CR', () {
      final parser = newParser();
      final lines = parser.parseLines('line1\rline2');
      expect(lines.length, 1);
      expect(lines[0].segments.single.text, 'line1line2');
    });

    test('明确同一输入下 parse 与 parseLines 的 segment 内容不同', () {
      final parser = newParser();
      const input = 'a\r\nb\rc';
      final parseSegments = parser.parse(input);
      final parsedLines = parser.parseLines(input);
      // parse：1 个 segment 中保留 CR
      expect(parseSegments.length, 1);
      expect(parseSegments[0].text, 'a\r\nb\rc');
      // parseLines：归一化后为 2 行（'a', 'bc'）
      expect(parsedLines.length, 2);
      expect(parsedLines[0].segments.single.text, 'a');
      expect(parsedLines[1].segments.single.text, 'bc');
    });
  });

  group('行解析缓存同一性（span 缓存的前提）', () {
    test('同一行再次 parseLines 返回的 ParsedLine 相同（identical）', () {
      final parser = newParser();
      final first = parser.parseLines('l0\nl1\nl2');
      final second = parser.parseLines('l0\nl1\nl2');
      expect(second.length, first.length);
      for (var i = 0; i < first.length; i++) {
        expect(
          identical(first[i], second[i]),
          isTrue,
          reason: 'line $i：相同内容再次解析返回同一实例',
        );
      }
    });

    test('即使位置改变，相同（开始样式, 文本）也返回同一实例', () {
      final parser = newParser();
      final first = parser.parseLines('l0\nl1\nl2');
      // 即使首行消失、所有行上移，内容相同的行仍被复用
      final second = parser.parseLines('l1\nl2\nl3');
      expect(identical(first[1], second[0]), isTrue);
      expect(identical(first[2], second[1]), isTrue);
      expect(identical(first[0], second[2]), isFalse);
    });
  });

  group('span 缓存同一性', () {
    test('对同一 ParsedLine 第二次调用 lineToTextSpan 返回同一 TextSpan', () {
      final parser = newParser();
      final lines = parser.parseLines('hello \x1b[32mworld');
      final span1 = parser.lineToTextSpan(
        lines[0],
        fontSize: 14,
        fontFamily: 'JetBrains Mono',
      );
      final span2 = parser.lineToTextSpan(
        lines[0],
        fontSize: 14,
        fontFamily: 'JetBrains Mono',
      );
      expect(identical(span1, span2), isTrue);
    });

    test('字体大小不同时不返回同一 TextSpan', () {
      final parser = newParser();
      final lines = parser.parseLines('x');
      final span1 = parser.lineToTextSpan(
        lines[0],
        fontSize: 14,
        fontFamily: 'JetBrains Mono',
      );
      final span2 = parser.lineToTextSpan(
        lines[0],
        fontSize: 16,
        fontFamily: 'JetBrains Mono',
      );
      expect(identical(span1, span2), isFalse);
    });
  });

  group('外观委托的 assert(identical) 约定', () {
    test('非 LineParser 生成的 ParsedLine 抛出 AssertionError', () {
      final parser = newParser();
      // 不在缓存中的实例（未经 parseLines 获取）
      final foreign = const ParsedLine(
        segments: [],
        endStyle: AnsiStyle.defaultStyle,
      );
      expect(
        () => parser.lineToTextSpan(
          foreign,
          fontSize: 14,
          fontFamily: 'JetBrains Mono',
        ),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => parser.effectiveLineBackgroundColor(foreign),
        throwsA(isA<AssertionError>()),
      );
    });

    test('parseLines 返回的 ParsedLine 能通过 assert', () {
      final parser = newParser();
      final lines = parser.parseLines('a');
      // 验证不抛异常返回（不以 throwsA 失败）
      expect(
        () => parser.effectiveLineBackgroundColor(lines[0]),
        returnsNormally,
      );
      expect(
        () => parser.lineToTextSpan(
          lines[0],
          fontSize: 14,
          fontFamily: 'JetBrains Mono',
        ),
        returnsNormally,
      );
    });
  });

  group('URL 维度的键语义（🤝#2 跨行 URL carry，扩展现有 4 组约定）', () {
    test('相同（开始样式, 开始 URL 状态, 文本）返回 identical', () {
      final parser = newParser();
      final first = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      final second = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      expect(identical(first[1], second[1]), isTrue);
    });

    test('即使（开始样式, 文本）相同，开始 URL 状态不同也非 identical', () {
      final parser = newParser();
      final linked = parser.parseLines('\x1b]8;;u\x07l1');
      final plain = parser.parseLines('l1');
      expect(
        linked.single.segments.single.text,
        plain.single.segments.single.text,
      );
      expect(linked.single.segments.single.url, 'u');
      expect(plain.single.segments.single.url, isNull);
      expect(identical(linked.single, plain.single), isFalse);
    });

    test('跨行链接的第 2 行只要键相同，独立重新解析也返回 identical', () {
      final parser = newParser();
      final x = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      final y = parser.parseLines('\x1b]8;;u\x07p\nl1');
      expect(identical(x[1], y[1]), isTrue);
    });

    test('含 OSC 8 的行也能通过外观 assert', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;u\x07l0');
      expect(
        () => parser.lineToTextSpan(
          lines[0],
          fontSize: 14,
          fontFamily: 'JetBrains Mono',
        ),
        returnsNormally,
      );
    });
  });
}
