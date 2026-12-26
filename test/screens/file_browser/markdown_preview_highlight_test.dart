import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/file_browser/markdown_preview_screen.dart';
import 'package:flutter_muxpod/theme/markdown_highlighter.dart';
import '../../helpers/fake_sftp_client.dart';
import 'helpers/markdown_preview_pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('MarkdownPreviewScreen - 按语言高亮（C-2、M-3）', () {
    testWidgets('指定语言 fenced code 以高亮（带颜色 span）方式显示', (tester) async {
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/docs/readme.md': bytes(
              '# Code\n\n```dart\nvoid main() { print(42); }\n```\n',
            ),
          },
        ),
      );
      expect(find.byType(MarkdownCodeBlock), findsOneWidget);
      final codeBlock = find.byType(MarkdownCodeBlock);

      // 代码块内的 RichText 含有指定颜色的文本 span（高亮）
      final rich = tester.widget<RichText>(
        find.descendant(of: codeBlock, matching: find.byType(RichText)),
      );
      expect(rich.text, isA<TextSpan>());
      expect(
        _hasColoredTextSpan(rich.text),
        isTrue,
        reason: 'keyword/number/string 等带有来自 DesignColors 的颜色',
      );
      // 显示代码内容
      expect(find.textContaining('void main'), findsOneWidget);
    });

    testWidgets('未指定语言的 fenced code 回退到默认绘制（D-2）', (tester) async {
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/docs/readme.md': bytes(
              '# Code\n\n```\nplain block\n```\n',
            ),
          },
        ),
      );
      // 无 class 属性 → 不生成 MarkdownCodeBlock（默认 pre 绘制）
      expect(find.byType(MarkdownCodeBlock), findsNothing);
      expect(find.textContaining('plain block'), findsWidgets);
    });

    test('MarkdownHighlighter: 超过 20K 字符时以纯文本显示（M-3）', () {
      final longCode = 'a' * (MarkdownHighlighter.kMaxHighlightChars + 1);
      final span = MarkdownHighlighter(
        isDark: false,
      ).highlight(longCode, 'dart');
      expect(span.children, isNull);
      expect(span.text, longCode); // 未高亮，原样返回
    });

    test('MarkdownHighlighter: comment 为斜体，颜色随 isDark 切换', () {
      const code = '// comment\nfinal x = 1; // trailing';
      final dark = MarkdownHighlighter(isDark: true).highlight(code, 'dart');
      final light = MarkdownHighlighter(isDark: false).highlight(code, 'dart');

      final darkSpans = _flatten(dark);
      final lightSpans = _flatten(light);
      // 两者都带有颜色 span（语言未知时也不会退化为纯文本）
      expect(darkSpans.any((s) => s.style?.color != null), isTrue);
      expect(lightSpans.any((s) => s.style?.color != null), isTrue);
      // 注释为斜体
      final italic = darkSpans.where(
        (s) => s.style?.fontStyle == FontStyle.italic,
      );
      expect(italic, isNotEmpty);
    });
  });

  group('MarkdownHighlighter.languageFromClassAttribute', () {
    test('从 language-xxx 中提取语言名', () {
      expect(
        MarkdownHighlighter.languageFromClassAttribute('language-dart'),
        'dart',
      );
      expect(
        MarkdownHighlighter.languageFromClassAttribute('language-cpp'),
        'cpp',
      );
      expect(
        MarkdownHighlighter.languageFromClassAttribute('language-bash'),
        'bash',
      );
    });

    test('前缀不匹配、为空、为 null 时返回 null', () {
      expect(MarkdownHighlighter.languageFromClassAttribute(null), isNull);
      expect(MarkdownHighlighter.languageFromClassAttribute(''), isNull);
      expect(
        MarkdownHighlighter.languageFromClassAttribute('language-'),
        isNull,
      );
      expect(MarkdownHighlighter.languageFromClassAttribute('plain'), isNull);
    });
  });
}

bool _hasColoredTextSpan(InlineSpan span) {
  if (span is TextSpan) {
    final text = span.text;
    if (text != null && text.isNotEmpty && span.style?.color != null) {
      return true;
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      if (_hasColoredTextSpan(child)) return true;
    }
  }
  return false;
}

List<TextSpan> _flatten(TextSpan span) {
  final out = <TextSpan>[];
  void walk(InlineSpan s) {
    if (s is TextSpan) {
      out.add(s);
      for (final child in s.children ?? const <InlineSpan>[]) {
        walk(child);
      }
    }
  }

  walk(span);
  return out;
}
