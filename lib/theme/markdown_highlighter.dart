import 'package:flutter/material.dart';
import 'package:highlight/highlight.dart';
import 'package:highlight/languages/all.dart';

import 'design_colors.dart';

/// 负责 Markdown 代码块语法高亮的主题部件。
///
/// 同步执行 highlight 0.7.0，把代码转换为 [TextSpan] 树。
///
/// ## 语言获取（计划 §L3 C-2，不使用 syntaxHighlighter）
/// flutter_markdown_plus 的 `SyntaxHighlighter.format(String)` 无法传入语言，
/// 因此不使用它，而是从 `MarkdownBody(builders: {'code': …})` 的
/// `md.Element.attributes['class']`（`language-xxx`）中
/// 用 [languageFromClassAttribute] 抽取语言后做带语言的高亮。
///
/// ## 长度上限（计划 §L3 M-3）
/// highlight 在 build 期间同步执行，因此目标代码超过
/// [kMaxHighlightChars] 时不做高亮，直接按纯文本显示
/// （避免 UI 卡顿 / ANR）。
///
/// ## 色（Pattern Map）
/// 颜色只使用 DesignColors（禁止内联 HEX）。亮色主题
/// 把配色向黑色方向压暗（[Color.lerp]）以保证对比度。
class MarkdownHighlighter {
  MarkdownHighlighter({required this.isDark});

  /// 参与高亮的代码块长度上限（字符数）。
  ///
  /// 超过时按纯文本显示（M-3）。参考值 20K chars。
  static const int kMaxHighlightChars = 20000;

  /// highlight 0.7.0 的引擎（进程内只创建一次并复用）。
  static final Highlight _highlight = Highlight()
    ..registerLanguages(allLanguages);

  /// 是否为暗色主题（用于切换颜色映射）。
  final bool isDark;

  /// 对代码做高亮并以 [TextSpan] 返回。
  ///
  /// [language] 是 highlight 的语言名（`language-dart` 中的 `dart` 部分）。
  /// 未知语言或 null 按 plaintext 处理（不高亮，使用默认色）。
  /// [baseStyle] 是基础样式（等宽等）。为 null 时 TextSpan
  /// 不带样式（跟随父级 DefaultTextStyle）。
  TextSpan highlight(String code, String? language, {TextStyle? baseStyle}) {
    // 长度上限：超过则直接按纯文本显示（M-3，规避同步执行的卡顿）
    if (code.length > kMaxHighlightChars) {
      return TextSpan(style: baseStyle, text: code);
    }
    final result = _highlight.parse(code, language: language ?? 'plaintext');
    final spans = <InlineSpan>[];
    _visitNodes(result.nodes ?? const [], spans);
    if (spans.isEmpty) {
      // 解析结果为空（极端输入等）时按纯文本显示
      return TextSpan(style: baseStyle, text: code);
    }
    return TextSpan(style: baseStyle, children: spans);
  }

  /// 从 `class` 属性（`language-xxx`）中抽取语言名。
  ///
  /// markdown 7.3.1 的 `FencedCodeBlockSyntax` 会给围栏代码块的
  /// `code` 元素设置 `class = 'language-$lang'`（仅在指定语言时）。
  /// 前缀不匹配或为空时返回 null（行内代码、无语言的代码块）。
  static String? languageFromClassAttribute(String? className) {
    if (className == null) return null;
    const prefix = 'language-';
    if (!className.startsWith(prefix)) return null;
    final name = className.substring(prefix.length).trim();
    return name.isEmpty ? null : name;
  }

  /// 把 highlight 的节点树转换为 [InlineSpan] 列表。
  ///
  /// highlight 的节点分为带 className 的包装节点（children）与带值的
  /// 叶子节点。叶子本身没有 className，因此把父级
  /// 配色作为 [inheritedStyle] 继承下来再上色（已实测确认）。
  void _visitNodes(
    List<Node> nodes,
    List<InlineSpan> out, [
    TextStyle? inheritedStyle,
  ]) {
    for (final node in nodes) {
      final style = _spanStyle(node.className) ?? inheritedStyle;
      final hasChildren = (node.children?.isNotEmpty ?? false);
      if (hasChildren) {
        final children = <InlineSpan>[];
        _visitNodes(node.children!, children, style);
        out.add(TextSpan(children: children, style: style));
      } else if (node.value != null && node.value!.isNotEmpty) {
        out.add(TextSpan(text: node.value, style: style));
      }
    }
  }

  /// 类名对应的 [TextStyle]（未注册的类或 null 只用默认色）。
  TextStyle? _spanStyle(String? className) {
    if (className == null) return null;
    final color = _colorFor(className);
    if (color == null) return null;
    final style = TextStyle(color: color);
    if (className == 'comment' || className == 'emphasis') {
      return style.copyWith(fontStyle: FontStyle.italic);
    }
    if (className == 'strong') {
      return style.copyWith(fontWeight: FontWeight.bold);
    }
    return style;
  }

  /// 类名 → 颜色（按 isDark 切换）。未注册则为默认色（null）。
  Color? _colorFor(String className) {
    final map = isDark ? _darkColors : _lightColors;
    return map[className];
  }

  /// 暗色主题的配色（基于 DesignColors）。
  static const Map<String, Color> _darkColors = {
    'comment': DesignColors.textMuted,
    'keyword': DesignColors.terminalMagenta,
    'selector-tag': DesignColors.terminalMagenta,
    'doctag': DesignColors.terminalMagenta,
    'string': DesignColors.terminalGreen,
    'regexp': DesignColors.terminalGreen,
    'meta': DesignColors.terminalGreen,
    'symbol': DesignColors.terminalGreen,
    'bullet': DesignColors.terminalGreen,
    'template-tag': DesignColors.terminalGreen,
    'template-variable': DesignColors.terminalGreen,
    'number': DesignColors.terminalYellow,
    'literal': DesignColors.terminalYellow,
    'title': DesignColors.terminalBlue,
    'function': DesignColors.terminalBlue,
    'section': DesignColors.terminalBlue,
    'name': DesignColors.terminalBlue,
    'type': DesignColors.terminalCyan,
    'built_in': DesignColors.terminalCyan,
    'params': DesignColors.terminalCyan,
    'attr': DesignColors.warning,
    'attribute': DesignColors.warning,
    'variable': DesignColors.warning,
    'property': DesignColors.warning,
    'addition': DesignColors.success,
    'deletion': DesignColors.error,
  };

  /// 亮色主题的配色（把暗色配色压暗以保证对比度）。
  static final Map<String, Color> _lightColors = {
    for (final entry in _darkColors.entries)
      entry.key: Color.lerp(entry.value, Colors.black, 0.25)!,
  };
}
