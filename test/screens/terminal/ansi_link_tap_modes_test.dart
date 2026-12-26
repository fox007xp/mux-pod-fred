import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

import 'helpers/ansi_link_tap_harness.dart';

/// OSC 8 链接各模式点击与手势竞技场 widget 测试
/// （Issue #61、Phase 5 #16a、🤝#2/#3 需求）。
///
/// 被验证链路：点击 → recognizer/probe → onLinkTap → 链接协调器
/// → 确认弹窗/外部启动（通过 url_launcher MethodChannel mock 验证）。
/// blink 亮灭两相（H2）、同一 URL 两处共享（M4）、跨行链接次行点击（🤝#2）
/// 包含在内。
///
/// 系统侧约束（AndroidManifest queries、浏览器有无）不在验证范围内
/// （用 MethodChannel mock 测试，辅以真机验证）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const linkText =
      '\x1b]8;;https://example.com/page\x07visit example\x1b]8;;\x07 plain tail';

  group('普通模式（直接接 recognizer）', () {
    testWidgets('点击链接 → 确认弹窗 → 打开 → 外部启动', (tester) async {
      final harness = await pumpAnsiLinkTerminal(tester, text: linkText);

      await tapLinkText(tester, 'visit example');
      await tester.pumpAndSettle();

      // 手势竞技场：链接 recognizer 胜出，外层 GestureDetector 的 onTap
      // 不触发（不带文本位置解析能力是既有设计）。
      expect(harness.terminalTaps, 0);
      // 默认配置（openLinksDirectly = false）下会弹出确认框
      expect(find.text('Open Link?'), findsOneWidget);
      expect(harness.canLaunches, isEmpty);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(harness.canLaunches, hasLength(1));
      final launches = harness.launches.toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://example.com/page',
      );
    });

    testWidgets('点击链接外文字保持原逻辑（触发 onTap、不启动外部）', (tester) async {
      final harness = await pumpAnsiLinkTerminal(tester, text: linkText);

      await tapLinkText(tester, 'plain tail');
      await tester.pump();

      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
      expect(harness.terminalTaps, 1);
    });

    testWidgets('按住滑动在链接行也会触发（手势竞技场竞争回归）', (tester) async {
      final harness = await pumpAnsiLinkTerminal(tester, text: linkText);

      final position = linkSpanGlobalPosition(tester, 'visit example');
      final gesture = await tester.startGesture(position);
      // 确保消耗完长按识别时间（500ms 截止时间）
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 150));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await gesture.up();
      // 消耗松开长按、确认滑动的定时器（避免残留 pending Timer）
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      // 识别为长按滑动（向左）且链接 recognizer 不触发
      expect(harness.arrowSwipes, contains('Left'));
      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
    });
  });

  group('scrollSend 模式', () {
    testWidgets('点击链接 → 确认弹窗（取消则不启动）', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: linkText,
        mode: TerminalMode.scrollSend,
      );

      await tapLinkText(tester, 'visit example');
      await tester.pumpAndSettle();

      // scrollSend 按既有设计在外层不放置 onTap。链接上的点击
      // TextSpan recognizer 在手势竞技场胜出并打开弹窗。
      expect(harness.terminalTaps, 0);
      expect(find.text('Open Link?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(harness.launches, isEmpty);
    });

    testWidgets('链接上拖动 → 发送滚动刻度（不触发点击·验证两者兼容）', (tester) async {
      // 内容不足一屏（底部行内 padding 区域）时可能点不到位置，
      // 防止意外触发，因此把链接行放在填满视口的多行文本首行。
      final text =
          '\x1b]8;;https://example.com/page\x07visit example\x1b]8;;\x07\n'
          '${List.generate(40, (i) => "filler-$i").join("\n")}';
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: text,
        mode: TerminalMode.scrollSend,
      );

      // 1 个刻度 = 行高 × 1.5 = (14 × 1.2) × 1.5 = 25.2px
      const tickPx = 14.0 * 1.2 * 1.5;
      final position = linkSpanGlobalPosition(tester, 'visit example');
      final gesture = await tester.startGesture(position);
      await gesture.moveBy(Offset(0, -tickPx));
      await tester.pump();
      await gesture.moveBy(Offset(0, -tickPx));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // 拖动开始时 tap recognizer 放弃竞争而由拖动胜出（B5 实测确认的既有设计）。
      // 在 recognizer 参与竞争时第 1 次 move 会被 DragStart 吸收，因此
      // 发送第 2 次 move 的 1 个刻度。
      expect(harness.ticks, [1]);
      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
    });
  });

  group('选择模式（Listener 探针·🤝#3）', () {
    testWidgets('点击链接（探针路径）→ 确认弹窗 → 打开 → 外部启动', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: linkText,
        mode: TerminalMode.select,
      );

      await tapLinkText(tester, 'visit example');
      await tester.pumpAndSettle();

      // 探针捕获被 SelectionArea 吸收的点击，并经行注册解析路径
      // 交给 coordinator（选择模式下不创建链接 recognizer）
      expect(find.text('Open Link?'), findsOneWidget);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
        (harness.launches.single.arguments as Map)['url'],
        'https://example.com/page',
      );
    });

    testWidgets('长按（开始选择）不触发探针 = 与原来一致的选择操作', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: linkText,
        mode: TerminalMode.select,
      );

      await tester.longPress(find.textContaining('visit example'));
      await tester.pumpAndSettle();

      // 探针仅将短于 kLongPressTimeout 的按下到抬起判定为点击
      expect(find.text('Open Link?'), findsNothing);
      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
    });

    testWidgets('拖动选择不触发探针', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: linkText,
        mode: TerminalMode.select,
      );

      final position = linkSpanGlobalPosition(tester, 'visit example');
      final gesture = await tester.startGesture(position);
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(find.text('Open Link?'), findsNothing);
      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
    });

    testWidgets('水平滚动后（横向偏移 > 0）探针点击也能正确解析 url', (tester) async {
      // 测试环境 terminalWidth = 1120px > 视口宽 400px，因此
      // needsHorizontalScroll 启用（SizedBox 固定幅 + 水平 SingleChildScrollView）。
      // 在填充文本后放置链接并向左滚动，使行左端移出视口外
      // 在水平偏移大于 0 的状态下执行探针点击——
      // 验证 paragraph.globalToLocal 在水平偏移下也能正确换算坐标
      // 由回归测试保护（风险缓解的硬性要求）。
      const hscrollUrl = 'https://example.com/hscroll';
      final text =
          '${'x' * 24}\x1b]8;;$hscrollUrl\x07scrolled link\x1b]8;;\x07';
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: text,
        mode: TerminalMode.select,
      );

      final rp = renderParagraphOfRow(
        tester,
        find.textContaining('scrolled link'),
      );
      // 滚动前水平偏移为 0（行左端与视口左端重合）
      expect(rp.localToGlobal(Offset.zero).dx, moreOrLessEquals(0));

      // 向右滚动 80px → 行左端移出视口左侧
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();

      expect(
        rp.localToGlobal(Offset.zero).dx,
        lessThan(0),
        reason: '行左端在视口外 = 水平滚动偏移 > 0',
      );

      // 即使在水平偏移下，探针（paragraph.globalToLocal → getPositionForOffset
      // → 分段解析）返回正确的 url，并进入确认弹窗 → 外部启动流程
      await tapLinkText(tester, 'scrolled link');
      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect((harness.launches.single.arguments as Map)['url'], hscrollUrl);
    });
  });

  group('blink 两相的点击（H2·合并门禁）', () {
    testWidgets('光标行链接在闪烁 on 相与 off 相都会触发', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text:
            'row0\n\x1b]8;;https://example.com/blink\x07link here\x1b]8;;\x07\nrow2',
        cursorX: 0,
        cursorY: 1, // 让第 1 行（含链接的那行）成为光标所在行
      );

      // 在 on 相（WithCaret 路径）触发
      await ensureCaretPhase(tester, on: true);
      await tapLinkText(tester, 'link here');
      await tester.pumpAndSettle();
      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(harness.launches, isEmpty);

      // 在 off 相（提前 return → 委托给 lineToTextSpan 的路径）也会触发
      await ensureCaretPhase(tester, on: false);
      await tapLinkText(tester, 'link here');
      await tester.pumpAndSettle();
      expect(find.text('Open Link?'), findsOneWidget);
    });
  });

  group('同一 URL 的 recognizer 共享（M4）', () {
    testWidgets('同一 URL 的两处位置共用同一 recognizer 实例并都能触发', (tester) async {
      const dupUrl = 'https://example.com/dup';
      final text =
          '\x1b]8;;$dupUrl\x07first link\x1b]8;;\x07 mid \x1b]8;;$dupUrl\x07second link\x1b]8;;\x07';
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: text,
        openDirectly: true, // 不弹确认框直接验证连续两次点击
      );

      final rp = renderParagraphOfRow(
        tester,
        find.textContaining('first link'),
      );
      final recognizers = flattenTextSpans(rp.text)
          .map((entry) => entry.$1.recognizer)
          .whereType<TapGestureRecognizer>()
          .toList();
      expect(recognizers, hasLength(2));
      // 以 URL 为键共享同一实例（M4 契约）
      expect(identical(recognizers[0], recognizers[1]), isTrue);

      // 两处位置点击时都能触发
      await tapLinkText(tester, 'first link');
      await tester.pumpAndSettle();
      await tapLinkText(tester, 'second link');
      await tester.pumpAndSettle();

      final launches = harness.launches.toList();
      expect(launches, hasLength(2));
      expect(
        launches.every((call) => (call.arguments as Map)['url'] == dupUrl),
        isTrue,
      );
    });
  });

  group('跨行链接（🤝#2·行间 URL 延续）', () {
    testWidgets('点击后续行的链接区间可启动', (tester) async {
      const carryUrl = 'https://example.com/carry';
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text:
            '\x1b]8;;$carryUrl\x07first-line\nsecond-line-target\x1b]8;;\x07\nthird-line',
      );

      // 由于起始行链接未闭合而延续，后续行也带上相同样式的链接区间。
      // 点击跨行链接的后续行也能启动打开（🤝#2）。
      await tapLinkText(tester, 'second-line-target');
      await tester.pumpAndSettle();

      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect((harness.launches.single.arguments as Map)['url'], carryUrl);
    });
  });
}
