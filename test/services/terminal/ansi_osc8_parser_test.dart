import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/ansi_line_parser.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';

/// OSC 8 超链接支持（Issue #61、🤝#2 跨行 URL carry）的解析器单元测试。
///
/// - OSC（BEL/7-bit ST 终止、未终止）的消费与 OSC 字节不混入文本
/// - OSC 8 变体（带 params、URI 内 ';'、嵌套 URL 覆盖、close 先行、
///   无法解析的开始指令重置等）
/// - 跨行 URL carry（endUrl、行缓存键改为 (开始样式, 开始 URL 状态,
///   行文本) 三要素）
///
/// 设计依据：单一复合正则（architect D1/D2），URL 属性放在 AnsiSegment（D3），
/// 未终止 OSC 8 不截断而是 carry（🤝#2 已批准计划，覆盖了 architect v2 §7-1
/// 用例 6 的「截断」期望值）。
/// 键语义约定测试见 ansi_parse_semantics_test.dart 的
/// URL 维度 group；渲染见 ansi_span_renderer_link_test.dart。
void main() {
  AnsiParser newParser() => AnsiParser();

  group('OSC 变体', () {
    test('OSC 8 开始（ST 终止、带 params）到结束（空 URI）区间带上 url', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;id=x;https://ex.com\x1b\\link\x1b]8;;\x1b\\',
      );
      expect(segments.length, 1);
      expect(segments.single.text, 'link');
      expect(segments.single.url, 'https://ex.com');
    });

    test('OSC 8 开始（BEL 终止）与 ST 终止结果一致（Issue #61 必需要求）', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;;https://ex.com\x07link\x1b]8;;\x07',
      );
      expect(segments.single.text, 'link');
      expect(segments.single.url, 'https://ex.com');
    });

    test('OSC 2（标题）只消费不改变链接状态', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]2;my title\x07hello');
      expect(segments.single.text, 'hello');
      expect(segments.single.url, isNull);
    });

    test('链接内的 OSC 2（标题）保持 url 继续生效', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]8;;u\x07a\x1b]2;t\x07b');
      expect(segments.length, 2);
      expect(segments[0].text, 'a');
      expect(segments[0].url, 'u');
      expect(segments[1].text, 'b');
      expect(segments[1].url, 'u');
    });

    test('URI 内的 ; 贪婪地并入 URL', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]8;;https://ex.com/a;b\x07x');
      expect(segments.single.text, 'x');
      expect(segments.single.url, 'https://ex.com/a;b');
    });

    test('close 先行（未打开链接时的关闭指令）被忽略且不抛异常', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]8;;\x1b\\after');
      expect(segments.single.text, 'after');
      expect(segments.single.url, isNull);
    });

    test('嵌套 open 覆盖 URL', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;;https://a\x07first\x1b]8;;https://b\x07second\x1b]8;;\x07tail',
      );
      expect(segments.length, 3);
      expect(segments[0].text, 'first');
      expect(segments[0].url, 'https://a');
      expect(segments[1].text, 'second');
      expect(segments[1].url, 'https://b');
      expect(segments[2].text, 'tail');
      expect(segments[2].url, isNull);
    });

    test('忽略未知 params 键并提取 URL', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]8;unknown=key;https://ex.com\x07L');
      expect(segments.single.text, 'L');
      expect(segments.single.url, 'https://ex.com');
    });

    test('无法解析的开始指令（params 未闭合）重置链接状态', () {
      final parser = newParser();
      final segments = parser.parse('\x1b]8;;u\x07a\x1b]8;id=x\x07b');
      expect(segments.length, 2);
      expect(segments[0].text, 'a');
      expect(segments[0].url, 'u');
      expect(segments[1].text, 'b');
      expect(segments[1].url, isNull);
    });

    test('未终止的单独 ESC]8 也按无法解析的开始指令重置', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;u\x07a\x1b]8');
      expect(lines.single.segments.single.text, 'a');
      expect(lines.single.segments.single.url, 'u');
      expect(lines.single.endUrl, isNull);
    });

    test('未终止 OSC 8 不截断而是 carry（🤝#2）', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;https://ex.com/partial\nnext');
      expect(lines[0].segments, isEmpty);
      expect(lines[0].endUrl, 'https://ex.com/partial');
      expect(lines[1].segments.single.text, 'next');
      expect(lines[1].segments.single.url, 'https://ex.com/partial');
    });

    test('即使未终止，params 未闭合也不 carry（重置）', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;id=x\nnext');
      expect(lines[0].segments, isEmpty);
      expect(lines[0].endUrl, isNull);
      expect(lines[1].segments.single.text, 'next');
      expect(lines[1].segments.single.url, isNull);
    });

    test('在 parse 路径下未终止 OSC 8 之后的文本也带上 url', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;;https://ex.com/partial\x1b[31mRED',
      );
      expect(segments.single.text, 'RED');
      expect(segments.single.url, 'https://ex.com/partial');
      expect(segments.single.style.foreground, const Color(0xFFCD3131));
    });
  });

  group('行間 carry (🤝#2)', () {
    test('url 状态从起始行传递延续到后续行', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;https://ex.com\x07l0\nl1');
      expect(lines[0].segments.single.text, 'l0');
      expect(lines[0].segments.single.url, 'https://ex.com');
      expect(lines[0].endUrl, 'https://ex.com');
      expect(lines[1].segments.single.text, 'l1');
      expect(lines[1].segments.single.url, 'https://ex.com');
    });

    test('中间隔着空行也继续 carry', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;u\x07l0\n\nl1');
      expect(lines[0].segments.single.url, 'u');
      expect(lines[1].segments, isEmpty);
      expect(lines[1].endUrl, 'u');
      expect(lines[2].segments.single.text, 'l1');
      expect(lines[2].segments.single.url, 'u');
    });

    test('关闭后的行 url 恢复为 null（endUrl 推导）', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;u\x07l0\x1b]8;;\x07\nl1');
      expect(lines[0].segments.single.url, 'u');
      expect(lines[0].endUrl, isNull);
      expect(lines[1].segments.single.url, isNull);
    });

    test('endStyle 不混入 URL，URL 分离到 endUrl', () {
      final parser = newParser();
      final lines = parser.parseLines('\x1b]8;;u\x07\x1b[31ml0\nl1');
      // 链接中 SGR 改变 style 时，下一行会同时继承 style 与 url
      expect(lines[0].endStyle, const AnsiStyle(foreground: Color(0xFFCD3131)));
      expect(lines[0].endUrl, 'u');
      expect(
        lines[1].segments.single.style.foreground,
        const Color(0xFFCD3131),
      );
      expect(lines[1].segments.single.url, 'u');
    });
  });

  group('行缓存键三要素（开始样式, 开始 URL 状态, 行文本）', () {
    test('相同 (style, url, text) 返回 identical 实例', () {
      final parser = newParser();
      final first = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      final second = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      expect(identical(first[0], second[0]), isTrue);
      expect(identical(first[1], second[1]), isTrue);
    });

    test('即使 (style, text) 相同，开始 URL 状态不同也非 identical', () {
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

    test('跨行链接的第 2 行只要键相同，前一行内容不同也返回 identical', () {
      final parser = newParser();
      final x = parser.parseLines('\x1b]8;;u\x07l0\nl1');
      final y = parser.parseLines('\x1b]8;;u\x07p\nl1');
      expect(identical(x[1], y[1]), isTrue);
    });
  });

  group('OSC 字节不混入文本、与 SGR 组合', () {
    test('OSC 字节完全不混入 segment text', () {
      final parser = newParser();
      const input = '\x1b]8;id=x;https://ex.com\x1b\\link\x1b]8;;\x1b\\tail';
      final segments = parser.parse(input);
      final joined = segments.map((s) => s.text).join();
      expect(joined, 'linktail');
      for (final s in segments) {
        expect(s.text.contains('\x1b'), isFalse, reason: '${s.text} 中混入了 ESC');
        expect(s.text.contains(']8;'), isFalse, reason: '${s.text} 中混入了 OSC 8');
      }
    });

    test('链接中改变 SGR 保持 url 继续生效、仅改变样式', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;;u\x07\x1b[31mred\x1b[0mstill\x1b]8;;\x07tail',
      );
      expect(segments.length, 3);
      expect(segments[0].text, 'red');
      expect(segments[0].url, 'u');
      expect(segments[0].style.foreground, const Color(0xFFCD3131));
      expect(segments[1].text, 'still');
      expect(segments[1].url, 'u');
      expect(segments[1].style, AnsiStyle.defaultStyle);
      expect(segments[2].text, 'tail');
      expect(segments[2].url, isNull);
    });

    test('一行内可放置多个链接', () {
      final parser = newParser();
      final segments = parser.parse(
        '\x1b]8;;a\x07one\x1b]8;;\x07mid\x1b]8;;b\x07two\x1b]8;;\x07',
      );
      expect(segments.map((s) => s.text).toList(), ['one', 'mid', 'two']);
      expect(segments.map((s) => s.url).toList(), ['a', null, 'b']);
    });
  });

  group('extractOsc8Url（static 纯函数、固定 Dart 正则行为）', () {
    test('从 BEL 终止且无 params 中提取 URL', () {
      expect(
        AnsiLineParser.extractOsc8Url('\x1b]8;;https://ex.com\x07'),
        'https://ex.com',
      );
    });

    test('从 ST 终止且带 params 中提取 URL', () {
      expect(
        AnsiLineParser.extractOsc8Url('\x1b]8;id=x;https://ex.com\x1b\\'),
        'https://ex.com',
      );
    });

    test('空 URI 返回 null（链接结束）', () {
      expect(AnsiLineParser.extractOsc8Url('\x1b]8;;\x07'), isNull);
    });

    test('params 未闭合返回 null（无法解析）', () {
      expect(AnsiLineParser.extractOsc8Url('\x1b]8;id=x\x07'), isNull);
    });

    test('非 OSC 8 返回 null', () {
      expect(AnsiLineParser.extractOsc8Url('\x1b]2;title\x07'), isNull);
    });

    test('未终止序列中也能提取 URL（供 carry 使用）', () {
      expect(
        AnsiLineParser.extractOsc8Url('\x1b]8;;https://ex.com/partial'),
        'https://ex.com/partial',
      );
    });

    test('提取时包含 URI 内的 ;', () {
      expect(
        AnsiLineParser.extractOsc8Url('\x1b]8;;https://e.com/a;b\x07'),
        'https://e.com/a;b',
      );
    });
  });
}
