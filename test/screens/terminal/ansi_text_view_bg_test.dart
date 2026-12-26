import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

import '../../helpers/fake_settings_notifier.dart';

/// C-001：验证带背景色行的行末背景绘制及空行背景绘制。
///
/// 测试环境（Ahem 字体）无法复现真机字体「行尾空格不填背景」的行为，
/// 因此这里验证背景层（ColoredBox）的结构是否存在。真机视觉效果
/// 通过 REPRO 步骤 + 像素分析验证（见 bugfix 报告）。
class _FixedTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 800.0,
    calculatedFontSize: 14.0,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ANSI 緑背景 (42) = standardColors[2]
  const greenBackground = Color(0xFF0DBC79);
  // ANSI 赤背景 (41) = standardColors[1]
  const redBackground = Color(0xFFCD3131);
  // ANSI 青背景 (44) = standardColors[4]
  const blueBackground = Color(0xFF2472C8);
  // // 默认背景
  const defaultBackground = Color(0xFF1E1E1E);

  Widget buildSubject(String text) {
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => FakeSettingsNotifier()),
        terminalDisplayProvider.overrideWith(
          () => _FixedTerminalDisplayNotifier(),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: AnsiTextView(text: text, paneWidth: 80, paneHeight: 24),
        ),
      ),
    );
  }

  int countColoredBoxes(WidgetTester tester, Color color) {
    return tester
        .widgetList<ColoredBox>(
          find.byWidgetPredicate((w) => w is ColoredBox && w.color == color),
        )
        .length;
  }

  /// 从 RichText 的 InlineSpan 递归收集带文本的 TextSpan。
  /// （用于验证转为 opaque 的片段的 backgroundColor）
  List<TextSpan> collectTextSpans(InlineSpan span) {
    if (span is! TextSpan) return const [];
    return [
      if (span.text != null) span,
      ...span.children?.expand(collectTextSpans) ?? const [],
    ];
  }

  /// 从 widget 树中的所有 RichText 收集带文本的 TextSpan。
  List<TextSpan> collectAllTextSpans(WidgetTester tester) {
    return tester
        .widgetList<RichText>(find.byType(RichText))
        .expand((rt) => collectTextSpans(rt.text))
        .toList();
  }

  testWidgets('带背景色的行绘制背景层', (tester) async {
    // W1：无末尾重置（endStyle=green），因此行背景层保留
    await tester.pumpWidget(buildSubject('\x1b[42mgreen text'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, greenBackground), greaterThanOrEqualTo(1));
  });

  testWidgets('仅含 SGR 的空行也绘制背景层', (tester) async {
    await tester.pumpWidget(buildSubject('before\n\x1b[42m\nafter'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, greenBackground), greaterThanOrEqualTo(1));
  });

  testWidgets('默认背景的行没有额外背景层', (tester) async {
    await tester.pumpWidget(buildSubject('plain line'));
    await tester.pumpAndSettle();

    // 只有默认背景色的 ColoredBox（Container 自带），
    // 不存在行级额外背景层
    final rowLayers = tester
        .widgetList<ColoredBox>(
          find.byWidgetPredicate(
            (w) =>
                w is ColoredBox &&
                w.color == defaultBackground &&
                w.child is SizedBox,
          ),
        )
        .length;
    expect(rowLayers, 0);
  });

  testWidgets('背景层包在 IgnorePointer 中，不抢占点击', (tester) async {
    var tapped = false;
    // W8：无末尾重置（endStyle=green），因此行背景层保留
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(() => FakeSettingsNotifier()),
          terminalDisplayProvider.overrideWith(
            () => _FixedTerminalDisplayNotifier(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AnsiTextView(
              text: '\x1b[42mgreen',
              paneWidth: 80,
              paneHeight: 24,
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 背景 ColoredBox 的父链中存在 IgnorePointer
    final backgroundFinder = find.byWidgetPredicate(
      (w) => w is ColoredBox && w.color == greenBackground,
    );
    expect(backgroundFinder, findsWidgets);
    // 背景 ColoredBox 的祖先中存在 IgnorePointer
    final coloredBoxElement = tester.element(backgroundFinder.first);
    var hasIgnorePointerAncestor = false;
    coloredBoxElement.visitAncestorElements((ancestor) {
      if (ancestor.widget is IgnorePointer) {
        hasIgnorePointerAncestor = true;
        return false;
      }
      return true;
    });
    expect(hasIgnorePointerAncestor, isTrue);

    // 点击能传到 onTap（背景层不阻挡 hit test）
    await tester.tap(find.byType(AnsiTextView));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('S4 型：带末尾重置的行没有背景层', (tester) async {
    // W2：单色 + 末尾重置 → endStyle=default，余白为默认色（用户确认的规格）
    await tester.pumpWidget(buildSubject('\x1b[42mgreen text\x1b[0m'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, greenBackground), 0);
  });

  testWidgets('S3 型：多色 + 末尾重置无背景层，单元格背景由 span 负责', (tester) async {
    // W3：无背景层，RED/GREEN 由各 segment span 的 backgroundColor 绘制
    await tester.pumpWidget(buildSubject('\x1b[41mRED\x1b[42mGREEN\x1b[49m'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, redBackground), 0);
    expect(countColoredBoxes(tester, greenBackground), 0);

    final spans = collectAllTextSpans(tester);
    final red = spans.firstWhere((s) => s.text == 'RED');
    expect(red.style!.backgroundColor, redBackground);
    final green = spans.firstWhere((s) => s.text == 'GREEN');
    expect(green.style!.backgroundColor, greenBackground);
  });

  testWidgets('S1 型：中途重置且开头为默认区间时无背景层', (tester) async {
    // W4：PREFIX \x1b[44mBLUE\x1b[49m → endStyle=default → 余白为 default
    await tester.pumpWidget(buildSubject('PREFIX \x1b[44mBLUE\x1b[49m'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, blueBackground), 0);
  });

  testWidgets('HYP-4 型：中途默认区间以 opaque 方式填默认色', (tester) async {
    // W5：plain \x1b[44m tail → 有 endStyle=blue 背景层，"plain " span 为 opaque default
    await tester.pumpWidget(buildSubject('plain \x1b[44m tail'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, blueBackground), greaterThanOrEqualTo(1));

    final spans = collectAllTextSpans(tester);
    final plain = spans.firstWhere((s) => s.text == 'plain ');
    expect(plain.style!.backgroundColor, defaultBackground);
  });

  testWidgets('R10 型：末尾仅颜色 SGR 的行，其前面的 span 也为 opaque 默认色', (tester) async {
    // W6：'text \x1b[44m' → 有 endStyle=blue 背景层，"text " span 为 opaque default
    await tester.pumpWidget(buildSubject('text \x1b[44m'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, blueBackground), greaterThanOrEqualTo(1));

    final spans = collectAllTextSpans(tester);
    final text = spans.firstWhere((s) => s.text == 'text ');
    expect(text.style!.backgroundColor, defaultBackground);
  });

  testWidgets('EV-LOG-006 型：带真实颜色空格的行保留背景层', (tester) async {
    // W7：含 100 个真实空格的行（防 PR#98 行末填色功能回归）
    await tester.pumpWidget(buildSubject('\x1b[42mtext${' ' * 100}\x1b[0m'));
    await tester.pumpAndSettle();

    expect(countColoredBoxes(tester, greenBackground), greaterThanOrEqualTo(1));
  });
}
