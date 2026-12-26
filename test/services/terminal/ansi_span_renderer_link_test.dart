import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/terminal/ansi_models.dart';
import 'package:flutter_muxpod/services/terminal/ansi_span_renderer.dart';
import 'package:flutter_muxpod/theme/terminal_colors.dart';

/// 链接（OSC 8）TextSpan 渲染的单元测试。
///
/// - 装饰合成: `TextDecoration.combine` 列表追加方式（与 SGR 装饰合成，
///   不覆盖 — critic R7）
/// - 链接色的 pin: 应用位置在 `resolvePaintColors` 之后、dim 之前
///   （仅在未指定 SGR 前景色时使用 `TerminalColors.brightBlue`）
/// - 带 resolver 构建时绕过 span 缓存（不让 recognizer 混进缓存
///   — 设计 D5）
/// - 同一 URL 共享 recognizer（M4）、光标切分时 url 的继承、
///   blink 两个相位（H2）
///
/// 注: 因为只测渲染器，recognizer 的生命周期（创建/dispose）
/// 属于调用方 State 的职责，本测试不做 dispose（单元测试
/// 内创建的 recognizer 会随测试进程结束被回收）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const font = 'JetBrains Mono';
  const fontSize = 14.0;

  TextSpan leafOf(TextSpan span) => span.children!.single as TextSpan;

  group('装饰合成 (critic R7)', () {
    test('SGR underline + lineThrough 的链接会合成两种装饰与链接下划线', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [
          AnsiSegment(
            'link',
            AnsiStyle(underline: true, strikethrough: true),
            url: 'https://e.com',
          ),
        ],
        fontSize: fontSize,
        fontFamily: font,
      );
      final leaf = leafOf(span);
      // combine 列表「追加」方式: SGR 两种装饰 + 链接下划线（不是覆盖）
      expect(
        leaf.style!.decoration,
        TextDecoration.combine([
          TextDecoration.underline,
          TextDecoration.lineThrough,
          TextDecoration.underline,
        ]),
      );
      // lineThrough 没有消失（没有被链接下划线覆盖）
      expect(leaf.style!.decoration, isNot(TextDecoration.underline));
    });

    test('链接之外的 segment 不带链接下划线和 recognizer', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [AnsiSegment('plain', AnsiStyle())],
        fontSize: fontSize,
        fontFamily: font,
      );
      final leaf = leafOf(span);
      expect(leaf.style!.decoration, TextDecoration.none);
      expect(leaf.recognizer, isNull);
    });
  });

  group('链接色的 pin (resolvePaintColors 之后、dim 之前)', () {
    test('无 SGR 颜色的链接为 brightBlue', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [AnsiSegment('link', AnsiStyle(), url: 'https://e.com')],
        fontSize: fontSize,
        fontFamily: font,
      );
      expect(leafOf(span).style!.color, TerminalColors.brightBlue);
    });

    test('带 SGR 颜色的链接尊重 SGR 颜色', () {
      final renderer = AnsiSpanRenderer();
      const sgrRed = Color(0xFFCD3131);
      final span = renderer.toTextSpan(
        const [
          AnsiSegment(
            'link',
            AnsiStyle(foreground: sgrRed),
            url: 'https://e.com',
          ),
        ],
        fontSize: fontSize,
        fontFamily: font,
      );
      expect(leafOf(span).style!.color, sgrRed);
    });

    test('dim + 链接时链接色会叠加 dim 的 alpha（固定 pin 顺序）', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [AnsiSegment('link', AnsiStyle(dim: true), url: 'https://e.com')],
        fontSize: fontSize,
        fontFamily: font,
      );
      expect(
        leafOf(span).style!.color,
        TerminalColors.brightBlue.withValues(alpha: 0.5),
      );
    });

    test('链接之外保持原有颜色 (defaultForeground)', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [AnsiSegment('plain', AnsiStyle())],
        fontSize: fontSize,
        fontFamily: font,
      );
      expect(leafOf(span).style!.color, const Color(0xFFD4D4D4));
    });

    test('带背景色行上的链接保持 fg=链接色、bg=行背景以保证可读性', () {
      final renderer = AnsiSpanRenderer();
      const bg = Color(0xFF123456);
      final span = renderer.toTextSpan(
        const [
          AnsiSegment('link', AnsiStyle(background: bg), url: 'https://e.com'),
        ],
        fontSize: fontSize,
        fontFamily: font,
      );
      final leaf = leafOf(span);
      expect(leaf.style!.color, TerminalColors.brightBlue);
      expect(leaf.style!.backgroundColor, bg);
    });

    test('inverse 行上的链接也会应用链接色（符合 pin 位置）', () {
      final renderer = AnsiSpanRenderer();
      final span = renderer.toTextSpan(
        const [AnsiSegment('link', AnsiStyle(inverse: true), url: 'u')],
        fontSize: fontSize,
        fontFamily: font,
      );
      final leaf = leafOf(span);
      // 在 inverse 交换前景/背景之后应用链接色
      expect(leaf.style!.color, TerminalColors.brightBlue);
      expect(leaf.style!.backgroundColor, const Color(0xFFD4D4D4));
    });
  });

  group('resolver 与 span 缓存 (设计 D5)', () {
    test('带 resolver 构建两次的结果非 identical（绕过缓存）', () {
      final renderer = AnsiSpanRenderer();
      const line = ParsedLine(
        segments: [AnsiSegment('link', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      final s1 = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
        linkTapResolver: (url) => TapGestureRecognizer(),
      );
      final s2 = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
        linkTapResolver: (url) => TapGestureRecognizer(),
      );
      expect(identical(s1, s2), isFalse);
      expect(leafOf(s1).recognizer, isNotNull);
    });

    test('不带 resolver 时 identical（既有缓存约定的回归）、无 recognizer', () {
      final renderer = AnsiSpanRenderer();
      const line = ParsedLine(
        segments: [AnsiSegment('link', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      final s1 = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
      );
      final s2 = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
      );
      expect(identical(s1, s2), isTrue);
      // 已缓存的 span 里不含 recognizer
      expect(leafOf(s1).recognizer, isNull);
    });

    test('带 resolver 的构建不写入缓存（后续不带 resolver 的构建是新建）', () {
      final renderer = AnsiSpanRenderer();
      const line = ParsedLine(
        segments: [AnsiSegment('link', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      final withResolver = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
        linkTapResolver: (url) => TapGestureRecognizer(),
      );
      final without = renderer.lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: font,
      );
      // 如果 withResolver 写入了缓存，结果就会 identical
      expect(identical(withResolver, without), isFalse);
      expect(leafOf(without).recognizer, isNull);
    });
  });

  group('同一 URL 的 recognizer 共享 (M4)', () {
    test('同一 URL 的多个 segment 共享同一个 recognizer', () {
      final renderer = AnsiSpanRenderer();
      final recognizers = <String, TapGestureRecognizer>{};
      final span = renderer.toTextSpan(
        const [
          AnsiSegment('a', AnsiStyle(), url: 'u'),
          AnsiSegment('b', AnsiStyle(), url: 'u'),
          AnsiSegment('c', AnsiStyle(), url: 'other'),
        ],
        fontSize: fontSize,
        fontFamily: font,
        linkTapResolver: (url) =>
            recognizers.putIfAbsent(url, () => TapGestureRecognizer()),
      );
      final leaves = span.children!.cast<TextSpan>().toList();
      expect(leaves.length, 3);
      expect(identical(leaves[0].recognizer, leaves[1].recognizer), isTrue);
      expect(identical(leaves[0].recognizer, leaves[2].recognizer), isFalse);
      expect(leaves[0].recognizer, recognizers['u']);
    });

    test('被光标切分成 2 段的同一 URL 也共享同一个 recognizer', () {
      final renderer = AnsiSpanRenderer();
      final recognizers = <String, TapGestureRecognizer>{};
      const line = ParsedLine(
        segments: [AnsiSegment('linktext', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      final span = renderer.lineToTextSpanWithCaret(
        line,
        fontSize: fontSize,
        fontFamily: font,
        caretCharOffset: 4,
        padColumns: 0,
        caret: const WidgetSpan(child: SizedBox(width: 2, height: 2)),
        linkTapResolver: (url) =>
            recognizers.putIfAbsent(url, () => TapGestureRecognizer()),
      );
      final parts = span.children!.toList();
      expect(parts.length, 3);
      final frag1 = parts[0] as TextSpan;
      final frag2 = parts[2] as TextSpan;
      expect(frag1.text, 'link');
      expect(frag2.text, 'text');
      expect(identical(frag1.recognizer, frag2.recognizer), isTrue);
      expect(frag1.recognizer, recognizers['u']);
    });
  });

  group('光标切分时 url 的继承与 blink 两个相位 (H2)', () {
    test('光标切分出的两段都继承 url（修复 url 丢失）', () {
      final renderer = AnsiSpanRenderer();
      final invoked = <String>[];
      const line = ParsedLine(
        segments: [AnsiSegment('linktext', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      renderer.lineToTextSpanWithCaret(
        line,
        fontSize: fontSize,
        fontFamily: font,
        caretCharOffset: 4,
        padColumns: 0,
        caret: const WidgetSpan(child: SizedBox(width: 2, height: 2)),
        linkTapResolver: (url) {
          invoked.add(url);
          return TapGestureRecognizer();
        },
      );
      // resolver 在两段上都以正确的 url ('u') 被调用 = url 没有丢失
      expect(invoked, ['u', 'u']);
    });

    test('blink off 相位 (caret == null) 也会透传 resolver 并带上 recognizer', () {
      final renderer = AnsiSpanRenderer();
      const line = ParsedLine(
        segments: [AnsiSegment('link', AnsiStyle(), url: 'u')],
        endStyle: AnsiStyle.defaultStyle,
      );
      final off1 = renderer.lineToTextSpanWithCaret(
        line,
        fontSize: fontSize,
        fontFamily: font,
        caretCharOffset: 0,
        padColumns: 0,
        caret: null,
        linkTapResolver: (url) => TapGestureRecognizer(),
      );
      final off2 = renderer.lineToTextSpanWithCaret(
        line,
        fontSize: fontSize,
        fontFamily: font,
        caretCharOffset: 0,
        padColumns: 0,
        caret: null,
        linkTapResolver: (url) => TapGestureRecognizer(),
      );
      // off 相位也带 recognizer（提前 return 时的 resolver 透传）
      expect(leafOf(off1).recognizer, isNotNull);
      // 没有走缓存路径（非 identical）
      expect(identical(off1, off2), isFalse);
    });
  });
}
