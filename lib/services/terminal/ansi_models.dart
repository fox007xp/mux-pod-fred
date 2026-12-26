import 'package:flutter/material.dart';

/// ANSI 文本样式
class AnsiStyle {
  final Color? foreground;
  final Color? background;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final bool dim;
  final bool inverse;

  const AnsiStyle({
    this.foreground,
    this.background,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.dim = false,
    this.inverse = false,
  });

  AnsiStyle copyWith({
    Color? foreground,
    Color? background,
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikethrough,
    bool? dim,
    bool? inverse,
    bool clearForeground = false,
    bool clearBackground = false,
  }) {
    return AnsiStyle(
      foreground: clearForeground ? null : (foreground ?? this.foreground),
      background: clearBackground ? null : (background ?? this.background),
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      underline: underline ?? this.underline,
      strikethrough: strikethrough ?? this.strikethrough,
      dim: dim ?? this.dim,
      inverse: inverse ?? this.inverse,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnsiStyle &&
          foreground == other.foreground &&
          background == other.background &&
          bold == other.bold &&
          italic == other.italic &&
          underline == other.underline &&
          strikethrough == other.strikethrough &&
          dim == other.dim &&
          inverse == other.inverse;

  @override
  int get hashCode => Object.hash(
    foreground,
    background,
    bold,
    italic,
    underline,
    strikethrough,
    dim,
    inverse,
  );

  static const AnsiStyle defaultStyle = AnsiStyle();
}

/// ANSI 文本片段
class AnsiSegment {
  final String text;
  final AnsiStyle style;

  /// OSC 8 超链接的 URL。null 表示不在链接内。
  ///
  /// 不放在 AnsiStyle 里：AnsiStyle 的 ==/hashCode 只针对装饰属性，
  /// 是值对象等价性；混入 URL 会改变样式
  /// 等价性的语义（设计 D3）。URL 状态作为行缓存 key 的
  /// 独立要素（起始样式、起始 URL 状态、行文本）处理。
  /// （🤝#2 行間 URL carry）。
  final String? url;

  const AnsiSegment(this.text, this.style, {this.url});
}

/// 解析后的行数据
class ParsedLine {
  /// 该行的片段列表
  final List<AnsiSegment> segments;

  /// 该行结束时的样式（延续到下一行）
  final AnsiStyle endStyle;

  /// 该行结束时的 OSC 8 链接状态（延续到下一行，🤝#2 行间 carry）。
  /// null 表示下一行从链接外开始。
  final String? endUrl;

  const ParsedLine({
    required this.segments,
    required this.endStyle,
    this.endUrl,
  });

  /// 是否为空行
  bool get isEmpty => segments.isEmpty || segments.every((s) => s.text.isEmpty);
}
