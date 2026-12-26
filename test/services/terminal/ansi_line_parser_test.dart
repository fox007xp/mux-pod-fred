import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/ansi_line_parser.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';
import 'package:flutter_muxpod/services/terminal/ansi_sgr_parser.dart';

/// [AnsiLineParser.overlayLineLinks]（herdr OSC 8 超链接
/// 叠加）的记忆化缓存、已知名单（[AnsiLineParser.contains]）与区间
/// 裁剪、空区间、重叠处理）的单元测试。
///
/// 测试中通过 [AnsiParser] 委托调用，叠加后的具体呈现细节（列换算、
/// 已有链接优先规则等）已由 widget 层测试（`herdr_hyperlink_overlay_test.dart`）
/// 覆盖，因此本文件只测本类契约（缓存、已知名单与
/// 确定性的区间处理规则）。
/// 这里直接使用 [AnsiLineParser]，不走 [AnsiParser.lineToTextSpan]，因为后者会牵涉
/// GoogleFonts 字体加载（异步且依赖 assets），给这里要测的
/// contains()/缓存契约引入无关的字体资源失败因素。
AnsiLineParser newLineParser() => AnsiLineParser(sgr: AnsiSgrParser());

void main() {
  group('overlayLineLinks 的记忆化缓存', () {
    test('相同 line 实例（identical）且 ranges 内容一致时返回同一个实例', () {
      final parser = AnsiParser();
      final line = parser.parseLines('click here')[0];
      const ranges = [CharLinkRange(start: 6, end: 10, url: 'https://a/')];

      final first = parser.overlayLineLinks(line, ranges: ranges);
      // 传入另一个内容相同但实例不同的 ranges（应按值相等判断）。
      final second = parser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://a/')],
      );

      expect(identical(first, second), isTrue);
    });

    test('ranges 内容改变时返回新实例（只缓存最近一次结果）', () {
      final parser = AnsiParser();
      final line = parser.parseLines('click here')[0];

      final first = parser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://a/')],
      );
      final second = parser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://b/')],
      );

      expect(identical(first, second), isFalse);
      expect(
        second.segments.where((s) => s.url != null).single.url,
        'https://b/',
      );
    });

    test('ranges 为空时原样返回原 line（不新建实例）', () {
      final parser = AnsiParser();
      final line = parser.parseLines('plain text')[0];

      final result = parser.overlayLineLinks(line, ranges: const []);

      expect(identical(result, line), isTrue);
    });

    test('调用后修改传入的 ranges 也不会污染缓存判断（防御性拷贝）', () {
      // 如果缓存直接保存了调用方的 ranges 列表引用，
      // 那么调用方事后把这个列表改作它用时，
      // 下次调用时 _sameRanges 就会误判相等并返回过期旧行，
      // 通过 List.unmodifiable 拷贝副本可以避免这个问题。
      final lineParser = newLineParser();
      final line = lineParser.parseLines('click here')[0];

      final ranges = <CharLinkRange>[
        const CharLinkRange(start: 6, end: 10, url: 'https://a/'),
      ];
      final first = lineParser.overlayLineLinks(line, ranges: ranges);
      expect(
        first.segments.where((s) => s.url != null).single.url,
        'https://a/',
      );

      // 调用完成后，调用方把同一个列表对象修改成其它用途的内容
      // （模拟缓冲区复用场景）。
      ranges.clear();
      ranges.add(const CharLinkRange(start: 6, end: 10, url: 'https://b/'));

      // 再传一个新的（不同实例）ranges，其值等于刚才修改后的内容，
      // 若缓存保存的是原列表引用，就会与修改后的值误判一致，
      // 从而错误返回旧行（如带 'https://a/' 链接的行）。
      final second = lineParser.overlayLineLinks(
        line,
        ranges: [const CharLinkRange(start: 6, end: 10, url: 'https://b/')],
      );

      expect(
        second.segments.where((s) => s.url != null).single.url,
        'https://b/',
      );
    });
  });

  group('contains() 的含义（是否为最近一次 parseLines 产出的行实例）', () {
    test('overlayLineLinks 产出的行调用 contains() 返回 true', () {
      final lineParser = newLineParser();
      final line = lineParser.parseLines('click here')[0];
      final overlaid = lineParser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://a/')],
      );

      expect(overlaid, isNot(same(line)));
      expect(lineParser.contains(overlaid), isTrue);
    });

    test('原行在下次 parseLines 中被清出缓存后，叠加出来的行也不再算已知', () {
      final lineParser = newLineParser();
      final line = lineParser.parseLines('click here')[0];
      final overlaid = lineParser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://a/')],
      );

      // 先确认当前处于已知的初始状态。
      expect(lineParser.contains(overlaid), isTrue);

      // 用完全不同的文本调用 parseLines 替换行缓存内容
      // （原来的 'click here' 行匹配不到新 key，被逐出 _lineCache）。
      lineParser.parseLines('completely different content that never repeats');

      // 叠加行因为其原行已不在最新行缓存中而不再视为已知。
      expect(lineParser.contains(overlaid), isFalse);
    });

    test('把 overlayLineLinks 的返回值再次作为 line 传入会触发 AssertionError（禁止叠加第二层）', () {
      // contains() 只认「原始行或其最近一层叠加结果」，
      // 不会把更深层叠加结果算作已知。若把 overlayLineLinks 的输出再传回去，
      // 第二层结果会用非原行的 key 注册进 _overlays，
      // 导致 contains() 的一层校验漏判，进而让 lineToTextSpan 的 assert 失效。
      // 为防止这种情况，overlayLineLinks 自身的输入断言比 contains()
      // 更严格，只接受「parseLines 直接返回的那个实例本身」
      // 。
      final lineParser = newLineParser();
      final line = lineParser.parseLines('click here')[0];
      final overlaid = lineParser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 6, end: 10, url: 'https://a/')],
      );

      expect(
        () => lineParser.overlayLineLinks(
          overlaid,
          ranges: const [CharLinkRange(start: 0, end: 4, url: 'https://b/')],
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('overlayLineLinks 的区间处理（边界裁剪、空区间、区间重叠）', () {
    test('丢弃 start >= end 的区间（包含裁剪后变成空区间的情形）', () {
      final parser = AnsiParser();
      final line = parser.parseLines('abcdef')[0];

      // end ≤ start 的无效区间被忽略，只保留有效区间。
      final result = parser.overlayLineLinks(
        line,
        ranges: const [
          CharLinkRange(start: 3, end: 3, url: 'https://empty/'),
          CharLinkRange(start: 5, end: 2, url: 'https://backwards/'),
          CharLinkRange(start: 0, end: 2, url: 'https://valid/'),
        ],
      );

      final linked = result.segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, 'ab');
      expect(linked.single.url, 'https://valid/');
    });

    test('end 超出该行字符串长度的区间会被截断到行尾位置', () {
      final parser = AnsiParser();
      final line = parser.parseLines('abc')[0];

      final result = parser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 0, end: 999, url: 'https://tail/')],
      );

      expect(result.segments, hasLength(1));
      expect(result.segments.single.text, 'abc');
      expect(result.segments.single.url, 'https://tail/');
    });

    test('区间发生重叠时优先采用 ranges 中排在前面的区间（规则确定）', () {
      final parser = AnsiParser();
      final line = parser.parseLines('abcdef')[0];

      final result = parser.overlayLineLinks(
        line,
        ranges: const [
          CharLinkRange(start: 0, end: 4, url: 'https://first/'),
          CharLinkRange(start: 2, end: 6, url: 'https://second/'),
        ],
      );

      // 0–3 列归第一个区间，4–5 列作为未被覆盖的剩余部分归第二个区间。
      final linked = result.segments.where((s) => s.url != null).toList();
      expect(linked.map((s) => s.text).toList(), ['abcd', 'ef']);
      expect(linked[0].url, 'https://first/');
      expect(linked[1].url, 'https://second/');
    });

    test('已有链接的位置不被覆盖（防御性确认，与叠加逻辑一样优先保留已有 url）', () {
      final parser = AnsiParser();
      final line = parser.parseLines(
        '\x1b]8;;https://existing/\x07linked\x1b]8;;\x07',
      )[0];
      expect(line.segments.single.url, 'https://existing/');

      final result = parser.overlayLineLinks(
        line,
        ranges: const [CharLinkRange(start: 0, end: 6, url: 'https://new/')],
      );

      // 内容未变即返回同一实例（证明已有 url 未被覆盖）。
      expect(identical(result, line), isTrue);
      expect(result.segments.single.url, 'https://existing/');
    });
  });
}
