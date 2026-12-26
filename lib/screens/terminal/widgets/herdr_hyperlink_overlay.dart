// Herdr OSC 8 超链接：将已对齐的链接范围叠加到已解析文本行上
//
// 不依赖链接数据的具体来源（`PaneHyperlinks` / `ScrollbackLinkCache`），
// 只接收抽象输入：行号（与 parsedLines 下标一致的 0 基索引）→
// 该行链接范围列表的映射。
//
// 实际的 ParsedLine 构建（边界拆分、相邻合并、记忆化、注册到已知集合）
// 委托给 `AnsiLineParser.overlayLineLinks`（通过 `AnsiParser`）完成。
// 这里只负责列 → 字符偏移转换（使用 [FontCalculator]，不重复实现
// 宽度计算）以及剔除已有 url 的区间。
library;

import '../../../services/herdr/hyperlink/herdr_hyperlink_alignment.dart'
    show HerdrHyperlinkRange;
import '../../../services/terminal/ansi_parser.dart';
import '../../../services/terminal/font_calculator.dart';

export '../../../services/herdr/hyperlink/herdr_hyperlink_alignment.dart'
    show HerdrHyperlinkRange;

/// 将每行的链接范围叠加到已解析的行上。
///
/// - [parser]：生成目标行的 [AnsiParser]（`AnsiDisplayModel.parser`）。
///   前提条件是 [line] 属于 [parser] 已知的行实例（即 `parseLines`/`overlayLineLinks`
///   返回的实例）。
/// - [linksByLine] 的键与 [parsedLines] 相同，为 0 基行索引
///   （即已对齐的正文行号）。
/// - 没有链接的行，或区间转换后无变化的行，直接返回**同一个
///   `ParsedLine` 实例**（保持实例身份不变，确保 `AnsiLineRow`
///   能复用手势识别器）。
/// - 如果片段已有 `url`，优先保留原有 `url` 而不覆盖
///   （herdr helper 提供的链接通常不会与解析器解析出的链接冲突，
///   此处为防御性处理）。
/// - 不抛出异常。
List<ParsedLine> overlayHerdrHyperlinks({
  required AnsiParser parser,
  required List<ParsedLine> parsedLines,
  required Map<int, List<HerdrHyperlinkRange>> linksByLine,
}) {
  if (linksByLine.isEmpty) return parsedLines;

  var anyChanged = false;
  final result = List<ParsedLine>.generate(parsedLines.length, (index) {
    final ranges = linksByLine[index];
    if (ranges == null || ranges.isEmpty) return parsedLines[index];
    final overlaid = _overlayLine(parser, parsedLines[index], ranges);
    if (!identical(overlaid, parsedLines[index])) anyChanged = true;
    return overlaid;
  }, growable: false);

  return anyChanged ? result : parsedLines;
}

/// 将按列表示的 [ranges] 叠加到 [line] 上，负责列 → 字符偏移转换
/// 以及剔除已有 url 的区间，实际的行对象构建委托给
/// [AnsiParser.overlayLineLinks]（`AnsiLineParser.overlayLineLinks`）
/// 下方指定的解析器方法完成。
ParsedLine _overlayLine(
  AnsiParser parser,
  ParsedLine line,
  List<HerdrHyperlinkRange> ranges,
) {
  final lineText = line.segments.map((s) => s.text).join();
  if (lineText.isEmpty) return line;

  // 各片段的 [start, end) 边界（以字符偏移为单位）。
  final segmentBounds = <int>[0];
  var acc = 0;
  for (final segment in line.segments) {
    acc += segment.text.length;
    segmentBounds.add(acc);
  }
  final lineLength = acc;
  if (lineLength == 0) return line;

  int segmentIndexAt(int pos) {
    for (var i = 0; i < line.segments.length; i++) {
      if (pos >= segmentBounds[i] && pos < segmentBounds[i + 1]) return i;
    }
    return line.segments.length - 1;
  }

  // 将列范围转为字符偏移区间。endCol 是闭区间右端，
  // 因此取下一列（endCol + 1）的字符偏移作为开区间终点。
  // 列 → 字符偏移的转换复用光标计算的同一路径（不重复实现
  // 宽度计算）。
  //
  // 剔除已有 url 的区间（部分重叠时只切出没有
  // 已有 url 的部分。`overlayLineLinks` 内部也会做防御性复核，
  // 这里先确保叠加进来的只是 herdr 提供的新链接区间）。
  final charRanges = <CharLinkRange>[];
  for (final range in ranges) {
    final start = FontCalculator.columnToCharOffset(
      lineText,
      range.startCol,
    ).clamp(0, lineLength);
    final end = FontCalculator.columnToCharOffset(
      lineText,
      range.endCol + 1,
    ).clamp(0, lineLength);
    if (end <= start) continue;

    var cursor = start;
    while (cursor < end) {
      final segIdx = segmentIndexAt(cursor);
      final segEnd = segmentBounds[segIdx + 1] < end
          ? segmentBounds[segIdx + 1]
          : end;
      if (line.segments[segIdx].url == null) {
        charRanges.add(
          CharLinkRange(start: cursor, end: segEnd, url: range.url),
        );
      }
      cursor = segEnd;
    }
  }
  if (charRanges.isEmpty) return line;

  return parser.overlayLineLinks(line, ranges: charRanges);
}
