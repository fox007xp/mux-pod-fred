import 'package:flutter_muxpod/screens/terminal/widgets/herdr_hyperlink_overlay.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试辅助：用真实的 [AnsiParser.parseLines] 解析单行文本并返回
///（[overlayHerdrHyperlinks] 要求传入的行是「AnsiLineParser 已知的实例」，
/// 直接传手工构造的 `ParsedLine` 会触发 `overlayLineLinks` 内 `contains(line)` 断言失败）。
ParsedLine _lineOf(AnsiParser parser, String text) =>
    parser.parseLines(text)[0];

void main() {
  group('overlayHerdrHyperlinks', () {
    test('ASCII 行：只有指定范围挂上 url，前后保持纯文本样式', () {
      final parser = AnsiParser();
      final line = _lineOf(parser, 'click here for more');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 6,
              endCol: 9,
              url: 'https://example.com/',
            ),
          ],
        },
      );

      expect(identical(result[0], line), isFalse);
      final segments = result[0].segments;
      expect(segments.map((s) => s.text).join(), 'click here for more');
      final linked = segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, 'here');
      expect(linked.single.url, 'https://example.com/');
    });

    test('CJK 全角字符后面按列换算位置后正确挂上链接', () {
      // 全角汉字显示宽度为 2（占第 0–1 列），后面的 "AB" 在第 2、3 列。
      final parser = AnsiParser();
      final line = _lineOf(parser, '中AB');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 2,
              endCol: 3,
              url: 'https://a.example/',
            ),
          ],
        },
      );

      final segments = result[0].segments;
      expect(segments.map((s) => s.text).join(), '中AB');
      // 全角汉字上不挂链接。
      final ahead = segments.firstWhere((s) => s.text.contains('中'));
      expect(ahead.url, isNull);
      final linked = segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, 'AB');
    });

    test('挂在 CJK 全角字符上的链接包含该全角字符整体', () {
      // 两个全角汉字显示宽度共 4（第 0–3 列，每字占 2 列），后面的 "AB" 在第 4、5 列。
      // 链接覆盖范围含前一个字的后半格在内共第 0–3 列（整个双字词）。
      final parser = AnsiParser();
      final line = _lineOf(parser, '中文AB');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 0,
              endCol: 3,
              url: 'https://cjk.example/',
            ),
          ],
        },
      );

      final segments = result[0].segments;
      expect(segments.map((s) => s.text).join(), '中文AB');
      final linked = segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, '中文');
      expect(linked.single.url, 'https://cjk.example/');
      final tail = segments.firstWhere((s) => s.text == 'AB');
      expect(tail.url, isNull);
    });

    test('endCol 超过行文本实际长度时按行末截断（clamp）', () {
      // 即使 helper 侧按帧宽度（如 80 列）给出很大的 endCol，
      // pane read 正文末尾空白被裁掉后行会更短。
      // columnToCharOffset 遇到越界列号会按字符串长度截断（clamp），
      // 因此链接会覆盖整行。
      final parser = AnsiParser();
      final line = _lineOf(parser, 'abc');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 0,
              endCol: 79,
              url: 'https://overflow.example/',
            ),
          ],
        },
      );

      final segments = result[0].segments;
      expect(segments, hasLength(1));
      expect(segments.single.text, 'abc');
      expect(segments.single.url, 'https://overflow.example/');
    });

    test('一直延续到行末的链接（endCol = 最后一列）包含最后一个字符', () {
      final parser = AnsiParser();
      final line = _lineOf(parser, 'tail');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 0,
              endCol: 3,
              url: 'https://tail.example/',
            ),
          ],
        },
      );

      final segments = result[0].segments;
      expect(segments, hasLength(1));
      expect(segments.single.text, 'tail');
      expect(segments.single.url, 'https://tail.example/');
    });

    test('相邻但不同的 URL 不合并，按边界拆成独立片段', () {
      final parser = AnsiParser();
      final line = _lineOf(parser, 'foobar');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 0,
              endCol: 2,
              url: 'https://foo.example/',
            ),
            HerdrHyperlinkRange(
              startCol: 3,
              endCol: 5,
              url: 'https://bar.example/',
            ),
          ],
        },
      );

      final segments = result[0].segments;
      expect(segments.map((s) => s.text).toList(), ['foo', 'bar']);
      expect(segments[0].url, 'https://foo.example/');
      expect(segments[1].url, 'https://bar.example/');
    });

    test('无链接的行或范围不相交的行返回同一个 ParsedLine 实例', () {
      final parser = AnsiParser();
      // 用同一个 parser 一次 parseLines 得到多行（把各行内容设成不同值，
      // 保证行级缓存键互不混淆）。
      final lines = parser.parseLines('no links here\nhas a link');
      final unaffected = lines[0];
      final linked = lines[1];

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: lines,
        linksByLine: {
          1: const [
            HerdrHyperlinkRange(
              startCol: 8,
              endCol: 9,
              url: 'https://link.example/',
            ),
          ],
        },
      );

      // 未变化的行（下标 0）保持同一个实例。
      expect(identical(result[0], unaffected), isTrue);
      // 发生变化的行（下标 1）生成新实例。
      expect(identical(result[1], linked), isFalse);
    });

    test('linksByLine 为空时不改变原列表直接返回', () {
      final parser = AnsiParser();
      final input = parser.parseLines('plain');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: input,
        linksByLine: const {},
      );

      expect(identical(result, input), isTrue);
    });

    test('片段已有 url 时保留原 url 不覆盖', () {
      final parser = AnsiParser();
      // 整行已被原有 OSC 8 链接（解析器解析出的链接）覆盖。
      final line = _lineOf(
        parser,
        '\x1b]8;;https://existing.example/\x07existing link text\x1b]8;;\x07',
      );
      expect(line.segments.single.url, 'https://existing.example/');

      final result = overlayHerdrHyperlinks(
        parser: parser,
        parsedLines: [line],
        linksByLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 0,
              endCol: 18,
              url: 'https://from-helper.example/',
            ),
          ],
        },
      );

      // 原 url 覆盖整行，因此无变化并返回同一实例。
      expect(identical(result[0], line), isTrue);
      expect(result[0].segments.single.url, 'https://existing.example/');
    });
  });
}
