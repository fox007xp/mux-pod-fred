import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/terminal/font_calculator.dart';
import 'package:flutter_muxpod/services/terminal/terminal_font_styles.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

import '../../helpers/fake_settings_notifier.dart';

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

  testWidgets('renders plain text without crashing', (tester) async {
    await tester.pumpWidget(buildSubject('hello world'));
    await tester.pumpAndSettle();
    expect(find.textContaining('hello'), findsOneWidget);
  });

  testWidgets('renders ANSI colored text', (tester) async {
    await tester.pumpWidget(buildSubject('\x1B[31mred\x1B[0m text'));
    await tester.pumpAndSettle();
    expect(find.textContaining('red'), findsOneWidget);
  });

  testWidgets('long text wraps to multiple text widgets', (tester) async {
    final text = 'line1\nline2\nline3';
    await tester.pumpWidget(buildSubject(text));
    await tester.pumpAndSettle();
    expect(find.textContaining('line1'), findsOneWidget);
    expect(find.textContaining('line2'), findsOneWidget);
    expect(find.textContaining('line3'), findsOneWidget);
  });

  testWidgets('tapping terminal calls onTap', (tester) async {
    var tapped = false;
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
              text: 'hello',
              paneWidth: 80,
              paneHeight: 24,
              onTap: () => tapped = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AnsiTextView));
    expect(tapped, isTrue);
  });

  testWidgets('line height uses FontCalculator.lineHeightRatio (1.2)', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => FakeSettingsNotifier(
              settings: const AppSettings(
                keepScreenOn: false,
                adjustMode: 'manual',
                fontSize: 14.0,
              ),
            ),
          ),
          terminalDisplayProvider.overrideWith(
            () => _FixedTerminalDisplayNotifier(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AnsiTextView(
              text: 'a\nb\nc\nd\ne',
              paneWidth: 80,
              paneHeight: 24,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final listView = tester.widget<ListView>(find.byType(ListView));
    expect(listView.itemExtent, closeTo(14.0 * 1.2, 0.001));
  });

  testWidgets(
    'content shorter than viewport aligns to bottom via top padding',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              () => FakeSettingsNotifier(
                settings: const AppSettings(
                  keepScreenOn: false,
                  adjustMode: 'manual',
                  fontSize: 14.0,
                ),
              ),
            ),
            terminalDisplayProvider.overrideWith(
              () => _FixedTerminalDisplayNotifier(),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 400.0,
                child: AnsiTextView(
                  text: 'a\nb\nc\nd\ne',
                  paneWidth: 80,
                  paneHeight: 24,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 5 行 × 16.8px = 84px 在 400px 视口里做底端对齐时，
      // 顶部内边距为 400 - 84 = 316px。
      final listView = tester.widget<ListView>(find.byType(ListView));
      final padding = (listView.padding as EdgeInsets).top;
      expect(padding, closeTo(400.0 - 5 * 14.0 * 1.2, 0.001));
    },
  );

  testWidgets('content fills viewport uses no top padding', (tester) async {
    final text = List.generate(40, (i) => 'line-$i').join('\n');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsProvider.overrideWith(
            () => FakeSettingsNotifier(
              settings: const AppSettings(
                keepScreenOn: false,
                adjustMode: 'manual',
                fontSize: 14.0,
              ),
            ),
          ),
          terminalDisplayProvider.overrideWith(
            () => _FixedTerminalDisplayNotifier(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400.0,
              child: AnsiTextView(text: text, paneWidth: 80, paneHeight: 24),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 40 行 × 16.8px = 672px > 400px，所以没有内边距（保持原有行为）。
    final listView = tester.widget<ListView>(find.byType(ListView));
    final padding = (listView.padding as EdgeInsets).top;
    expect(padding, 0.0);
  });

  // ===== Issue #70: 光标直接插入文本布局（取消合成） =====

  Widget buildCaretSubject(
    String text, {
    int cursorX = 0,
    int cursorY = 0,
    int paneHeight = 3,
    PaneCaret? caret,
  }) {
    return ProviderScope(
      overrides: [
        settingsProvider.overrideWith(
          () => FakeSettingsNotifier(
            settings: const AppSettings(
              keepScreenOn: false,
              adjustMode: 'manual',
              fontSize: 14.0,
            ),
          ),
        ),
        terminalDisplayProvider.overrideWith(
          () => _FixedTerminalDisplayNotifier(),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400.0,
            child: AnsiTextView(
              text: text,
              paneWidth: 20,
              paneHeight: paneHeight,
              cursorX: cursorX,
              cursorY: cursorY,
              caret: caret,
            ),
          ),
        ),
      ),
    );
  }

  final caretFinder = find.byWidgetPredicate(
    (w) => w is ColoredBox && w.color == DesignColors.primary,
  );

  testWidgets('caret is rendered inline inside the RichText (not composited)', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildCaretSubject('abc\ndef\nghi', cursorX: 2, cursorY: 1),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsOneWidget);
    // 不是合成（Stack+Positioned），而是作为 RichText 的子节点存在
    expect(
      find.ancestor(of: caretFinder, matching: find.byType(RichText)),
      findsOneWidget,
    );
    expect(find.byType(Positioned), findsNothing);
  });

  testWidgets('caret sits on the cursor row and within the text extent', (
    tester,
  ) async {
    // 光标在第 1 行第 2 个字符之后（行 span 被拆成 xx + caret + def）
    await tester.pumpWidget(
      buildCaretSubject('xxdef\nabcdefgh\nzz', cursorX: 2, cursorY: 0),
    );
    await tester.pumpAndSettle();

    final caretRect = tester.getRect(caretFinder);
    final below = tester.getRect(find.textContaining('abcdefgh'));
    const fontSize = 14.0;
    final lineHeight = FontCalculator.lineHeightRatio * fontSize;

    // 纵向: 光标中心在第 1 行（比下面那行高一行）＝行没有错位
    expect(caretRect.center.dy, closeTo(below.center.dy - lineHeight, 2.0));
    // 横向: 用与应用相同的字符宽度测量前进 2 个字符的位置（与文本绘制位置一致）
    final charWidth = FontCalculator.measureCharWidth('JetBrains Mono', 14.0);
    expect(caretRect.left, closeTo(below.left + charWidth * 2, 1.0));
  });

  testWidgets('caret is a thin vertical bar of fontSize height', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildCaretSubject('abc\ndef\nghi', cursorX: 2, cursorY: 1),
    );
    await tester.pumpAndSettle();

    final rect = tester.getRect(caretFinder);
    expect(rect.width, 2.0);
    // FakeSettingsNotifier 的默认 fontSize 是 14
    expect(rect.height, 14.0);
  });

  testWidgets('caret blinks off after 500ms and back on', (tester) async {
    await tester.pumpWidget(
      buildCaretSubject('abc\ndef\nghi', cursorX: 2, cursorY: 1),
    );
    await tester.pumpAndSettle();
    expect(caretFinder, findsOneWidget);

    // 精确推进时钟（pumpAndSettle 会推进时间，所以不用）
    await tester.pump(const Duration(milliseconds: 600));
    expect(caretFinder, findsNothing);

    await tester.pump(const Duration(milliseconds: 600));
    expect(caretFinder, findsOneWidget);
  });

  testWidgets('caret on empty line renders at line start', (tester) async {
    await tester.pumpWidget(
      buildCaretSubject('abc\n\nghi', cursorX: 0, cursorY: 1),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsOneWidget);
    // 空行的行首: 高度方向在第 2 行的位置
    final caretRect = tester.getRect(caretFinder);
    final firstRow = tester.getRect(find.textContaining('abc'));
    final lineHeight = FontCalculator.lineHeightRatio * 14.0;
    expect(caretRect.center.dy, closeTo(firstRow.center.dy + lineHeight, 3.0));
    // 行首: 与第 1 行文本左端位置相同
    expect(caretRect.left, closeTo(firstRow.left, 2.0));
  });

  testWidgets('caret beyond line end is padded to the cursor column', (
    tester,
  ) async {
    // 空行上 cursorX=3: 光标在 3 个单元格的内边距之后
    await tester.pumpWidget(
      buildCaretSubject('abc\n\nghi', cursorX: 3, cursorY: 1),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsOneWidget);
  });

  testWidgets('caret lands after a full-width character (column boundary)', (
    tester,
  ) async {
    // 「中」占 2 列宽: cursorX=2 是「中」之后的字符边界
    await tester.pumpWidget(
      buildCaretSubject('中b\nxx\nzz', cursorX: 2, cursorY: 0),
    );
    await tester.pumpAndSettle();

    final caretRect = tester.getRect(caretFinder);
    final below = tester.getRect(find.textContaining('xx'));
    // 光标位于 1 个全角字符 = 2 个半角字符宽的位置
    // （跟随实际回退字体的绘制宽度，正是直接插入方式的本质）
    final painter = TextPainter(
      text: TextSpan(
        text: '中',
        style: TerminalFontStyles.getTextStyle(
          'JetBrains Mono',
          fontSize: 14.0,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    expect(caretRect.left, closeTo(below.left + painter.width, 1.0));
  });

  // ===== Phase 4: herdr caret（PaneCaret）绘制 =====

  testWidgets('herdr caret (0,0) is a valid position and is rendered', (
    tester,
  ) async {
    // 合法的 (0,0) 不是「未知」，会作为有效坐标绘制。
    await tester.pumpWidget(
      buildCaretSubject(
        'abc\ndef\nghi',
        caret: const PaneCaret(
          x: 0,
          y: 0,
          visible: true,
          shape: 1,
          frameWidth: 20,
          frameHeight: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsOneWidget);
    // 绘制在第 1 行行首（与原来走 cursorX/cursorY 的转换路径相同）。
    final caretRect = tester.getRect(caretFinder);
    final firstRow = tester.getRect(find.textContaining('abc'));
    expect(caretRect.center.dy, closeTo(firstRow.center.dy, 3.0));
    expect(caretRect.left, closeTo(firstRow.left, 2.0));
  });

  testWidgets('hidden caret (visible=false) is not rendered even with x/y', (
    tester,
  ) async {
    // visible=false（相当于观测到 cursor:null）时，MuxPod 侧的光标
    // 不绘制。也不会回退到 cursorX/cursorY（旧值）。
    await tester.pumpWidget(
      buildCaretSubject(
        'abc\ndef\nghi',
        cursorX: 2,
        cursorY: 1,
        caret: const PaneCaret(
          x: 2,
          y: 1,
          visible: false,
          shape: 0,
          frameWidth: 20,
          frameHeight: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsNothing);
  });

  testWidgets('caret with unknown position (x/y null) is not rendered', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildCaretSubject(
        'abc\ndef\nghi',
        cursorX: 2,
        cursorY: 1,
        caret: const PaneCaret(
          x: null,
          y: null,
          visible: true,
          shape: 1,
          frameWidth: 20,
          frameHeight: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsNothing);
  });

  testWidgets('out-of-frame caret (x/y beyond frame size) is not rendered', (
    tester,
  ) async {
    // 超出 frame 尺寸（20x3）的坐标视为非法值不绘制（不会跑到左上角）。
    await tester.pumpWidget(
      buildCaretSubject(
        'abc\ndef\nghi',
        cursorX: 2,
        cursorY: 1,
        caret: const PaneCaret(
          x: 21,
          y: 1,
          visible: true,
          shape: 1,
          frameWidth: 20,
          frameHeight: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsNothing);
  });

  testWidgets('out-of-frame caret (y beyond frame height) is not rendered', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildCaretSubject(
        'abc\ndef\nghi',
        cursorX: 1,
        cursorY: 1,
        caret: const PaneCaret(
          x: 1,
          y: 3,
          visible: true,
          shape: 1,
          frameWidth: 20,
          frameHeight: 3,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(caretFinder, findsNothing);
  });
}
