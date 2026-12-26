import 'package:flutter/material.dart';

import 'ansi_line_parser.dart';
import 'ansi_models.dart';
import 'ansi_span_renderer.dart';
import 'ansi_sgr_parser.dart';

export 'ansi_line_parser.dart' show CharLinkRange;
export 'ansi_models.dart';
export 'ansi_span_renderer.dart' show LinkTapResolver;

/// ANSI 转义序列解析器
///
/// 把 capture-pane -e 的输出（带 ANSI 颜色的文本）
/// 转换为 TextSpan 的解析器。
///
/// 按职责重新设计（refactor-p1）后的公开门面。实际处理委托给
/// [AnsiSgrParser]（SGR 解释、调色板）/ [AnsiLineParser]（行拆分、行缓存）/
/// [AnsiSpanRenderer]（TextSpan 转换、span 缓存）。
class AnsiParser {
  /// SGR 参数解释器
  final AnsiSgrParser _sgr;

  /// 行解析器（持有行缓存）
  late final AnsiLineParser _lineParser;

  /// span 渲染器（持有 span 缓存）
  final AnsiSpanRenderer _spanRenderer;

  /// 默认前景色
  final Color defaultForeground;

  /// 默认背景色
  final Color defaultBackground;

  AnsiParser({
    this.defaultForeground = const Color(0xFFD4D4D4),
    this.defaultBackground = const Color(0xFF1E1E1E),
  }) : _sgr = AnsiSgrParser(
         defaultForeground: defaultForeground,
         defaultBackground: defaultBackground,
       ),
       _spanRenderer = AnsiSpanRenderer(
         defaultForeground: defaultForeground,
         defaultBackground: defaultBackground,
       ) {
    _lineParser = AnsiLineParser(sgr: _sgr);
  }

  /// 把 ANSI 文本拆分为 segment
  ///
  /// 不做规范化（CRLF/CR 替换）和分行，把整个输入当作一条流扫描
  /// （与 [parseLines] 走不同路径）。
  List<AnsiSegment> parse(String input) => _lineParser.parse(input);

  /// 把 ANSI 文本直接转换为 TextSpan
  TextSpan parseToTextSpan(
    String input, {
    required double fontSize,
    required String fontFamily,
  }) {
    final segments = _lineParser.parse(input);
    return _spanRenderer.toTextSpan(
      segments,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
  }

  /// 按行解析（用于虚拟滚动）
  ///
  /// 逐行单独解析，并把样式与 OSC 8 链接状态（endUrl）带到下一行
  /// （🤝#2 跨行 URL carry）。
  /// 返回的 [ParsedLine] 列表用于虚拟滚动时按行渲染。
  List<ParsedLine> parseLines(String input) => _lineParser.parseLines(input);

  /// 返回在 [line] 上叠加了按字符偏移的 URL 范围的行（仅委托）。
  ///
  /// 调用约定与 assert 参见 [AnsiLineParser.overlayLineLinks] 的
  /// 文档。
  ParsedLine overlayLineLinks(
    ParsedLine line, {
    required List<CharLinkRange> ranges,
  }) => _lineParser.overlayLineLinks(line, ranges: ranges);

  /// 把 segment 转换为 TextSpan
  TextSpan toTextSpan(
    List<AnsiSegment> segments, {
    required double fontSize,
    required String fontFamily,
  }) {
    return _spanRenderer.toTextSpan(
      segments,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
  }

  /// 把 ParsedLine 转换为 TextSpan
  ///
  /// 传入 [linkTapResolver] 时每次都构建带 recognizer 的 span，
  /// 既不读也不写 span 缓存（recognizer 的生命周期由调用方
  /// 负责）。为 null（默认）时仍走现有的缓存路径。
  TextSpan lineToTextSpan(
    ParsedLine line, {
    required double fontSize,
    required String fontFamily,
    LinkTapResolver? linkTapResolver,
  }) {
    assert(
      _lineParser.contains(line),
      'ParsedLine 必须由 AnsiLineParser.parseLines 返回'
      '（span 缓存键依赖实例同一性）',
    );
    return _spanRenderer.lineToTextSpan(
      line,
      fontSize: fontSize,
      fontFamily: fontFamily,
      linkTapResolver: linkTapResolver,
    );
  }

  /// 构建在指定字符位置直接插入 caret（任意内联元素）的行 span。
  ///
  /// 用于把 caret 直接嵌入文本布局中的准确位置，而不做「合成（Stack+Positioned）」
  /// 的 API（Issue #70 根本修复）。
  ///
  /// - [caretCharOffset]: 插入 caret 的 code unit 偏移。
  ///   可以是 segment 边界、行尾或空行（会被钳制）。
  /// - [padColumns]: 需要把 caret 放到行文本末尾更靠右的列时
  ///   填充的单元格数（用 No-Break Space 填充）。
  /// - [caret]: 要插入的内联元素。为 null 时返回透传 [linkTapResolver] 的
  ///   普通行 span（支持 blink off 相位的链接点击，H2）。
  /// - [linkTapResolver]: 给链接片段注入 recognizer 的解析器。
  ///   即便 caret 把 substring 切开，url 也会带到两个片段上。
  TextSpan lineToTextSpanWithCaret(
    ParsedLine line, {
    required double fontSize,
    required String fontFamily,
    required int caretCharOffset,
    required int padColumns,
    InlineSpan? caret,
    LinkTapResolver? linkTapResolver,
  }) {
    assert(
      _lineParser.contains(line),
      'ParsedLine 必须由 AnsiLineParser.parseLines 返回'
      '（span 缓存键依赖实例同一性）',
    );
    return _spanRenderer.lineToTextSpanWithCaret(
      line,
      fontSize: fontSize,
      fontFamily: fontFamily,
      caretCharOffset: caretCharOffset,
      padColumns: padColumns,
      caret: caret,
      linkTapResolver: linkTapResolver,
    );
  }

  /// 根据 segment/行样式决定绘制用的前景色、背景色以及「是否绘制背景」。
  ///
  /// inverse 时交换前景与背景。`paintBackground`（`inverse || 背景≠default`）
  /// 是判断是否需要行背景图层（[effectiveLineBackgroundColor]）的唯一来源
  /// （R3），而 segment→span 转换侧因为做了 opaque 化会始终设置背景色
  /// （HYP-4 opaque）。
  ({Color foreground, Color background, bool paintBackground})
  resolvePaintColors(AnsiStyle style) =>
      _spanRenderer.resolvePaintColors(style);

  /// 返回整行的有效背景色（延伸到行尾，用于空行背景）。
  ///
  /// tmux capture-pane 不输出「默认背景的末尾空单元格」，当行以有色
  /// 结束时才附加合成的 `\x1b[49m`（skeptic 实机实验、EV-LOG-006）。
  /// 因此行尾单元格的真实样式是「行内最后一次 SGR 生效后」=
  /// [ParsedLine.endStyle]，非空行也要从 endStyle 推导（旧前提「与最后一个 segment 相同」是 FALSE）。
  ///
  /// 例外: 最后一个 segment **带背景且以空白结尾**的行（例如 App 显式写出的
  /// 带颜色空格序列 EV-LOG-006 型），这些空白是真实存在的带色单元格，而实机
  /// Flutter 不绘制 span 末尾空白的背景（EV-LOG-003 before: 以 blue x=8..158
  /// 结束），因此保留最后一个 segment 颜色的全宽图层（不让 PR#98 的「填充到行尾」
  /// 回归）。最后一个 segment 不以空白结尾的行（S1/S3/S4），余白=endStyle。
  ///
  /// 与默认背景相同时返回 null（不需要背景图层）。
  Color? effectiveLineBackgroundColor(ParsedLine line) {
    assert(
      _lineParser.contains(line),
      'ParsedLine 必须由 AnsiLineParser.parseLines 返回'
      '（span 缓存键依赖实例同一性）',
    );
    return _spanRenderer.effectiveLineBackgroundColor(line);
  }
}
