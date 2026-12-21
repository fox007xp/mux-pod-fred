// 终端自实现的文本选择（AnsiTextView）：
// - 普通模式：长按不动 → 拖动选中 → 「复制」；长按后立刻滑动仍是方向键。
// - 选择模式：长按即进入选字。
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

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

const _lines = ['hello world alpha', 'foo bar baz', 'third line here'];
const _text = 'hello world alpha\nfoo bar baz\nthird line here\n';
const _text2 = 'new output line\nanother line\n';

/// 长按识别后的"按住不动"判定窗口（实现里是 350ms）。
const _holdWindow = Duration(milliseconds: 400);

const _copyLabel = 'Copy';
const _cancelLabel = 'Cancel';

/// 像素采样用的重绘边界 key。
const _probeKey = ValueKey('selection-probe-boundary');

Widget _subject({
  TerminalMode mode = TerminalMode.normal,
  List<String>? arrows,
  String text = _text,
  int cursorX = 0,
  int cursorY = 0,
  double fontSize = 10.0,
  void Function(String url)? onLinkTap,
}) {
  return ProviderScope(
    overrides: [
      settingsProvider.overrideWith(
        () => FakeSettingsNotifier(
          settings: AppSettings(adjustMode: 'none', fontSize: fontSize),
        ),
      ),
      terminalDisplayProvider.overrideWith(
        () => _FixedTerminalDisplayNotifier(),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RepaintBoundary(
          key: _probeKey,
          child: AnsiTextView(
            text: text,
            paneWidth: 80,
            paneHeight: 24,
            mode: mode,
            cursorX: cursorX,
            cursorY: cursorY,
            onArrowSwipe: arrows?.add,
            onLinkTap: onLinkTap,
          ),
        ),
      ),
    ),
  );
}

/// 挂载被测视图并等字体稳定。
///
/// 测试进程里第一帧用的是回退字体，真实字体（JetBrains Mono）异步加载后
/// 字符宽度会变（10 → 6）；按像素量坐标的用例必须等它加载完。
Future<void> pumpSubject(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pumpAndSettle();
}

/// 第 [row] 行行首附近的 global 位置。
Offset rowStart(WidgetTester tester, int row) =>
    tester.getTopLeft(find.byType(RichText).at(row)) + const Offset(1, 2);

/// 第 [row] 行在 [global] 位置的字符偏移（按实际排版计算，避免依赖字体度量）。
int offsetAt(WidgetTester tester, int row, Offset global) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.byType(RichText).at(row),
  );
  return paragraph.getPositionForOffset(paragraph.globalToLocal(global)).offset;
}

Future<void> holdStill(WidgetTester tester) async {
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await tester.pump(_holdWindow);
}

void main() {
  late String? clipboard;

  setUp(() {
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('普通模式：长按不动 → 拖动 → 复制整行', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    // 拖动中不显示操作条。
    expect(find.text(_copyLabel), findsNothing);

    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsOneWidget);
    expect(find.text(_cancelLabel), findsOneWidget);

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(clipboard, _lines[0]);
    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('普通模式：长按后立刻滑动 → 方向键，不进入选字', (tester) async {
    final arrows = <String>[];
    await pumpSubject(tester, _subject(arrows: arrows));

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump();
    // 滑过之后继续按住也不应进入选字。
    await tester.pump(_holdWindow);
    expect(arrows, ['Up']);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('普通模式：选字开始后的滑动只扩展选区，不发方向键', (tester) async {
    final arrows = <String>[];
    await pumpSubject(tester, _subject(arrows: arrows));

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    // 向上滑出第 0 行（夹回行首）并向右扩展。
    await gesture.moveBy(const Offset(60, -60));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(arrows, isEmpty);
    expect(find.text(_copyLabel), findsOneWidget);
  });

  testWidgets('普通模式：跨行选择复制', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    final target = rowStart(tester, 1) + const Offset(30, 0);
    await gesture.moveTo(target);
    await tester.pump();
    await gesture.up();
    await tester.pump();

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(
      clipboard,
      '${_lines[0]}\n${_lines[1].substring(0, offsetAt(tester, 1, target))}',
    );
  });

  testWidgets('普通模式：点终端清除选区', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(find.text(_copyLabel), findsOneWidget);

    await tester.tap(find.byType(AnsiTextView));
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
    expect(clipboard, isNull);
  });

  testWidgets('普通模式：取消按钮清除选区且不复制', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    await tester.tap(find.text(_cancelLabel));
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
    expect(clipboard, isNull);
  });

  testWidgets('普通模式：选区存在时内容更新，复制的是选字时的文本', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 轮询带来新内容。
    await tester.pumpWidget(_subject(text: _text2));
    await tester.pump();

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(clipboard, _lines[0]);
  });

  testWidgets('普通模式：只长按不动、不拖动，松开后不显示操作条', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('选择模式：长按即进入选字', (tester) async {
    await pumpSubject(tester, _subject(mode: TerminalMode.select));

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsOneWidget);
    await tester.tap(find.text(_copyLabel));
    await tester.pump();
    expect(clipboard, _lines[0]);
  });

  testWidgets('切换模式清除选区', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(find.text(_copyLabel), findsOneWidget);

    await tester.pumpWidget(_subject(mode: TerminalMode.select));
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('普通模式：选中的行有可见高亮', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_probeKey),
    );
    final image = await tester.runAsync(() => boundary.toImage());
    final bytes = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final topLeft = tester.getTopLeft(find.byType(RichText).at(0));
    // 行顶边缘（没有字形）应被高亮色覆盖，而不是终端背景色。
    final index =
        (topLeft.dy.round() * image!.width + topLeft.dx.round() + 20) * 4;
    expect(bytes!.getUint8(index + 1), greaterThan(60));
  });

  // 光标每 500ms 明暗交替：按下前错开 100ms，覆盖选字起点落在光标可见 / 隐藏
  // 两种相位。两种相位下复制的文本都必须一致。
  for (final pre in [0, 100, 200, 300, 400, 500]) {
    testWidgets('普通模式：光标行选字不受光标明暗相位影响（按下前 ${pre}ms）', (tester) async {
      await pumpSubject(tester, _subject(cursorX: 5, cursorY: 0));
      if (pre > 0) await tester.pump(Duration(milliseconds: pre));

      final paragraph = tester.renderObject<RenderParagraph>(
        find.byType(RichText).at(0),
      );
      // "w"（纯文本偏移 6）的左缘：光标占位符在不在，解析结果都应是 6。
      final hasCaret = paragraph.text.toPlainText().contains('\uFFFC');
      final wLeft = paragraph.getOffsetForCaret(
        TextPosition(offset: hasCaret ? 7 : 6),
        Rect.zero,
      );
      final start =
          tester.getTopLeft(find.byType(RichText).at(0)) +
          Offset(wLeft.dx + 1, 2);

      final gesture = await tester.startGesture(start);
      await holdStill(tester);
      await gesture.moveBy(const Offset(400, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      await tester.tap(find.text(_copyLabel));
      await tester.pump();

      expect(clipboard, 'world alpha');
    });
  }

  testWidgets('普通模式：指针被取消后不进入选字，之后的长按滑动仍是方向键', (tester) async {
    final arrows = <String>[];
    await pumpSubject(tester, _subject(arrows: arrows));

    final cancelled = await tester.startGesture(rowStart(tester, 0));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await cancelled.cancel();
    await tester.pump(_holdWindow);

    expect(find.text(_copyLabel), findsNothing);

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump();
    await gesture.up();
    // 等方向键高亮的 150ms 复位定时器走完。
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(arrows, ['Up']);
    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('选择模式：按操作条不会触发被盖住的链接', (tester) async {
    final links = <String>[];
    final linkLine = '\x1b]8;;https://example.com\x07${'x' * 80}\x1b]8;;\x07';
    final text = List.generate(
      100,
      (i) => i < 6 ? linkLine : 'row $i filler',
    ).join('\n');
    await pumpSubject(
      tester,
      _subject(mode: TerminalMode.select, text: text, onLinkTap: links.add),
    );

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(find.text(_copyLabel), findsOneWidget);

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(links, isEmpty);
    expect(clipboard, isNotNull);
  });

  testWidgets('普通模式：只长按不动就松手后，内容不冻结', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.up();
    await tester.pump();
    expect(find.text(_copyLabel), findsNothing);

    // 轮询带来新内容：没有选区时应立即显示。
    await tester.pumpWidget(_subject(text: _text2));
    await tester.pump();

    final firstRow = tester.renderObject<RenderParagraph>(
      find.byType(RichText).at(0),
    );
    expect(firstRow.text.toPlainText(), contains('new output line'));
  });

  testWidgets('普通模式：第二根手指被取消不打断第一根手指的选字', (tester) async {
    await pumpSubject(tester, _subject());

    final first = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    final second = await tester.startGesture(rowStart(tester, 1), pointer: 2);
    await tester.pump();
    await second.cancel();
    await tester.pump();

    await first.moveBy(const Offset(400, 0));
    await tester.pump();
    await first.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsOneWidget);
  });

  testWidgets('选择模式：选字松手后滚动位置不变', (tester) async {
    final text = List.generate(100, (i) => 'row $i filler line').join('\n');
    await pumpSubject(tester, _subject(mode: TerminalMode.select, text: text));

    final controller = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    controller.jumpTo(300);
    await tester.pump();
    expect(controller.offset, 300);

    final gesture = await tester.startGesture(rowStart(tester, 30));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(200, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsOneWidget);
    expect(controller.offset, 300);
  });

  testWidgets('普通模式：松手后出现起止手柄，拖动结束手柄可缩小选区', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final startHandle = find.byKey(const ValueKey('selection-handle-anchor'));
    final endHandle = find.byKey(const ValueKey('selection-handle-focus'));
    expect(startHandle, findsOneWidget);
    expect(endHandle, findsOneWidget);

    // 把结束手柄往左拖 30px。
    final center = tester.getCenter(endHandle);
    final drag = await tester.startGesture(center);
    await drag.moveBy(const Offset(-30, 0));
    await tester.pump();
    // 拖动中不显示操作条。
    expect(find.text(_copyLabel), findsNothing);
    await drag.up();
    await tester.pump();

    // 预期终点要在复制前算：复制后选区清除，光标重新画出来，段落里会多一个
    // 零宽占位符，按像素反查的偏移会多 1。
    final expectedEnd = offsetAt(tester, 0, center + const Offset(-30, 0));

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    // 复制的文本会去掉行尾空白。
    expect(clipboard, _lines[0].substring(0, expectedEnd).trimRight());
  });

  testWidgets('普通模式：拖动手柄不发方向键，选区保留', (tester) async {
    final arrows = <String>[];
    await pumpSubject(tester, _subject(arrows: arrows));

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('selection-handle-focus'))),
    );
    await drag.moveBy(const Offset(0, 40));
    await tester.pump();
    await drag.up();
    await tester.pump();

    expect(arrows, isEmpty);
    expect(find.text(_copyLabel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('selection-handle-anchor')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('selection-handle-focus')),
      findsOneWidget,
    );
  });

  testWidgets('普通模式：拖到视口底部边缘会自动滚动并扩展选区', (tester) async {
    final text = List.generate(100, (i) => 'row $i filler line').join('\n');
    await pumpSubject(tester, _subject(text: text));

    final controller = tester
        .widget<ListView>(find.byType(ListView))
        .controller!;
    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    final bottom = tester.getBottomRight(find.byType(ListView)).dy;
    await gesture.moveTo(Offset(20, bottom - 5));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(controller.offset, greaterThan(0));

    await gesture.up();
    await tester.pump();
    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(clipboard!.split('\n').length, greaterThan(3));
  });

  testWidgets('普通模式：把结束手柄拖到起点后松手，选区清除', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final startCenter = tester.getCenter(
      find.byKey(const ValueKey('selection-handle-anchor')),
    );
    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('selection-handle-focus'))),
    );
    // 拖到起点手柄的左侧：两端重合后选区折叠，手柄仍在（可以继续拖开）。
    await drag.moveTo(startCenter + const Offset(-10, 0));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('selection-handle-focus')),
      findsOneWidget,
    );
    await drag.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
    expect(find.byKey(const ValueKey('selection-handle-anchor')), findsNothing);
    expect(find.byKey(const ValueKey('selection-handle-focus')), findsNothing);

    // 内容不再冻结。
    await tester.pumpWidget(_subject(text: _text2));
    await tester.pump();
    final firstRow = tester.renderObject<RenderParagraph>(
      find.byType(RichText).at(0),
    );
    expect(firstRow.text.toPlainText(), contains('new output line'));
  });

  testWidgets('普通模式：抓结束手柄的圆钮拖动，端点不跳行', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(30, 0)); // 选中 "hello"
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 手柄命中区中心在圆钮上（行下方），从这里抓。
    final center = tester.getCenter(
      find.byKey(const ValueKey('selection-handle-focus')),
    );
    final rowTop = tester.getTopLeft(find.byType(RichText).at(0)).dy;
    expect(center.dy, greaterThan(rowTop + 8));

    final drag = await tester.startGesture(center);
    await drag.moveBy(const Offset(24, 0)); // 再往右 4 个字符
    await tester.pump();
    await drag.up();
    await tester.pump();

    final expectedEnd = offsetAt(tester, 0, Offset(center.dx + 24, rowTop + 2));
    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(clipboard, _lines[0].substring(0, expectedEnd).trimRight());
  });

  testWidgets('普通模式：端点拖过另一端后继续拖，固定端不动', (tester) async {
    await pumpSubject(tester, _subject());

    // 第 2 行（不是光标行，偏移与纯文本一致）上选中 [5, 12)。
    Offset at(int offset) {
      final finder = find.byType(RichText).at(2);
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      return tester.getTopLeft(finder) +
          Offset(
            paragraph
                .getOffsetForCaret(TextPosition(offset: offset), Rect.zero)
                .dx,
            2,
          );
    }

    final gesture = await tester.startGesture(at(5));
    await holdStill(tester);
    await gesture.moveTo(at(12));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // 把结束手柄拖过起点到 3，再到 2。
    final drag = await tester.startGesture(at(12));
    await drag.moveTo(at(3));
    await tester.pump();
    await drag.moveTo(at(2));
    await tester.pump();
    await drag.up();
    await tester.pump();

    await tester.tap(find.text(_copyLabel));
    await tester.pump();

    expect(clipboard, _lines[2].substring(2, 5));
  });

  testWidgets('普通模式：视口高度变化后手柄跟到新的行位置', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final handle = find.byKey(const ValueKey('selection-handle-focus'));
    final before = tester.getCenter(handle).dy;

    // 视口变高（相当于键盘收起）：内容贴底，行位置下移。
    tester.view.physicalSize = const Size(2400, 2700);
    addTearDown(tester.view.reset);
    await tester.pump();
    await tester.pump();

    final rowTop = tester.getTopLeft(find.byType(RichText).at(0)).dy;
    expect(tester.getCenter(handle).dy, greaterThan(before + 100));
    // 手柄命中区从行顶开始，高 = 行高 + 圆钮 12。
    expect(tester.getCenter(handle).dy, closeTo(rowTop + 12, 1.0));
  });

  testWidgets('普通模式：手柄与操作条重叠时，操作条按钮仍可点', (tester) async {
    final text = List.generate(100, (i) => 'row $i ${'x' * 70}').join('\n');
    await pumpSubject(tester, _subject(text: text));

    // 第一遍：只为量出操作条上「取消」的位置。
    var gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    final cancelRect = tester.getRect(find.text(_cancelLabel));
    await tester.tap(find.byType(AnsiTextView));
    await tester.pump();
    expect(find.text(_copyLabel), findsNothing);

    // 第二遍：让终点正好落在「取消」下面，手柄与按钮重叠。
    gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveTo(Offset(cancelRect.center.dx, rowStart(tester, 0).dy));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final handleRect = tester.getRect(
      find.byKey(const ValueKey('selection-handle-focus')),
    );
    final cancelButtonRect = tester.getRect(
      find.ancestor(
        of: find.text(_cancelLabel),
        matching: find.byType(TextButton),
      ),
    );
    final overlap = handleRect.intersect(cancelButtonRect);
    expect(overlap.width, greaterThan(8));
    expect(overlap.height, greaterThan(4));

    await tester.tapAt(overlap.center);
    await tester.pump();

    expect(find.text(_copyLabel), findsNothing);
  });

  testWidgets('普通模式：按住手柄不动超过长按时间，原选区保留', (tester) async {
    await pumpSubject(tester, _subject());

    final gesture = await tester.startGesture(rowStart(tester, 0));
    await holdStill(tester);
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('selection-handle-focus'))),
    );
    await holdStill(tester);
    await hold.up();
    await tester.pump();

    expect(find.text(_copyLabel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('selection-handle-anchor')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('selection-handle-focus')),
      findsOneWidget,
    );
  });
}
