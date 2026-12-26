import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../../theme/app_theme.dart';
import '../../../theme/design_colors.dart';
import '../../../theme/markdown_highlighter.dart';

/// 针对 Markdown `code` 元素的自定义构建器（C-2）。
///
/// 从 `md.Element.attributes['class']`（`language-xxx`）中提取语言，
/// **仅对指定了语言的围栏代码块**做语法高亮显示。
/// 不带 class 属性的元素（行内代码、未指定语言的围栏块）
/// 返回 null 回退到默认渲染（D-2 · 已实测确认 markdown 7.3.1 仅在
/// 指定语言时才添加 class）。
class MarkdownCodeElementBuilder extends MarkdownElementBuilder {
  MarkdownCodeElementBuilder({required this.isDark});

  final bool isDark;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final language = MarkdownHighlighter.languageFromClassAttribute(
      element.attributes['class'],
    );
    if (language == null) return null; // 回退到默认渲染
    return MarkdownCodeBlock(
      code: element.textContent,
      language: language,
      isDark: isDark,
    );
  }
}

/// 围栏代码块的高亮渲染（指定语言时）。
///
/// 用 [MarkdownHighlighter] 生成 TextSpan，并支持横向滚动显示。
/// 超过长度上限（kMaxHighlightChars）时不高亮，按纯文本显示（M-3）。
class MarkdownCodeBlock extends StatelessWidget {
  const MarkdownCodeBlock({
    super.key,
    required this.code,
    required this.language,
    required this.isDark,
  });

  final String code;
  final String language;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final baseStyle = AppTheme.monoTextStyle.copyWith(
      fontSize: 13,
      color: isDark ? DesignColors.textPrimary : DesignColors.textPrimaryLight,
    );
    final span = MarkdownHighlighter(
      isDark: isDark,
    ).highlight(code, language, baseStyle: baseStyle);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text.rich(span),
      ),
    );
  }
}
