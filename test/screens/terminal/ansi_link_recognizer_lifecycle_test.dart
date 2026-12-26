import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

import 'helpers/ansi_link_tap_harness.dart';

/// OSC 8 链接点击识别器生命周期与 scheme 守卫 widget 测试
/// （Issue #61、Phase 5 #16b）。
///
/// 验证对象: recognizer 生成时的 scheme 过滤（C1 规范化受理、不支持的
/// scheme 不触发）、行替换时的销毁、闪烁期间的累积回归（critic R1）。
/// recognizer 的生成者/销毁者是行 widget 的 State（D5-A 契约），
/// 测试固定其可观测行为。
///
/// OS 侧限制（AndroidManifest queries、浏览器有无）不在验证范围内
/// （MethodChannel mock 无法复现、由真机确认补充）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('scheme 过滤（recognizer 生成时、C1）', () {
    testWidgets('HTTPS: 大写写法经规范化后被受理并触发', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: '\x1b]8;;HTTPS://example.com/up\x07tap me\x1b]8;;\x07',
      );

      // 因 Uri.tryParse 的 scheme 小写规范化，被受理为 https
      // 并生成 recognizer（fail-closed 大写拒绝已在 C1 中弃用）
      expect(collectRecognizers(tester), hasLength(1));

      await tapLinkText(tester, 'tap me');
      await tester.pump();

      expect(harness.tappedUrls, ['HTTPS://example.com/up']);
    });

    testWidgets('不支持的 scheme 不生成 recognizer、带装饰且不可点击', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text:
            '\x1b]8;;javascript:alert(1)\x07javascript part\x1b]8;;\x07\n'
            '\x1b]8;;mailto:a@b.c\x07mailto part\x1b]8;;\x07\n'
            '\x1b]8;;file:/etc/passwd\x07file part\x1b]8;;\x07\n'
            '\x1b]8;;example.com/relative\x07relative part\x1b]8;;\x07',
      );

      // 非 https/http 不生成 recognizer（带装饰、不可点击＝D8 规格）
      expect(collectRecognizers(tester), isEmpty);

      // 带装饰（链接下划线）: 视觉上标示该区间是 OSC 8 区间
      final rp = renderParagraphOfRow(
        tester,
        find.textContaining('javascript part'),
      );
      final linkSpan = flattenTextSpans(
        rp.text,
      ).firstWhere((entry) => (entry.$1.text ?? '').contains('javascript'));
      expect(
        linkSpan.$1.style?.decoration?.contains(TextDecoration.underline),
        isTrue,
      );

      // 点击也不会到达启动链路（onLinkTap）
      await tapLinkText(tester, 'javascript part');
      await tapLinkText(tester, 'mailto part');
      await tapLinkText(tester, 'file part');
      await tapLinkText(tester, 'relative part');
      await tester.pump();

      expect(harness.tappedUrls, isEmpty);
      expect(harness.launches, isEmpty);
    });

    testWidgets('选择模式的探测路径中，不支持的 scheme 也被协调器忽略', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: '\x1b]8;;file:/etc/passwd\x07probe me\x1b]8;;\x07',
        mode: TerminalMode.select,
      );

      await tapLinkText(tester, 'probe me');
      await tester.pump();

      // 探测会解析区间 url，但被 scheme 守卫（双重防御）拦下，
      // 既不弹模态框也不启动
      expect(find.text('Open Link?'), findsNothing);
      expect(harness.launches, isEmpty);
    });
  });

  group('recognizer 生命周期（D5-A 契约）', () {
    testWidgets('行替换时旧 recognizer 被无异常销毁且新行可触发', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: '\x1b]8;;https://example.com/first\x07first link\x1b]8;;\x07',
      );
      await tapLinkText(tester, 'first link');
      // 因会打开确认模态框，在下一次点击被 barrier 吞掉前先关闭
      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(harness.tappedUrls, ['https://example.com/first']);

      // 在同一 widget 位置替换为另一行（didUpdateWidget 路径、
      // 相当于 ListView 虚拟化的行替换）
      await tester.pumpWidget(
        buildAnsiLinkSubject(
          harness,
          text: '\x1b]8;;https://example.com/second\x07second link\x1b]8;;\x07',
        ),
      );
      await tester.pumpAndSettle();

      // 旧 recognizer 漏 dispose、使用已 dispose 的 recognizer
      // 会被框架 assert 检出（确认无异常）
      expect(tester.takeException(), isNull);

      await tapLinkText(tester, 'second link');
      await tester.pump();
      expect(harness.tappedUrls, [
        'https://example.com/first',
        'https://example.com/second',
      ]);
    });

    testWidgets('闪烁（500ms × 多次）后 recognizer 数量不增加（累积回归）', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text:
            'row0\n\x1b]8;;https://example.com/blink\x07link here\x1b]8;;\x07\nrow2',
        cursorX: 0,
        cursorY: 1, // 把链接行设为光标行，让闪烁重建每 500ms 跑一次
      );

      final before = collectRecognizers(tester);
      expect(before, hasLength(1));

      // 500ms 闪烁 × 4 次（含 on/off 两相的 span 重建）
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }

      final after = collectRecognizers(tester);
      expect(after, hasLength(before.length));
      // 因 identical 判定复用 State，不会累积（critic R1 回复）
      expect(identical(before.single, after.single), isTrue);
      expect(harness.launches, isEmpty);
    });

    testWidgets('模式变化（normal → select）时 recognizer 被销毁', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: '\x1b]8;;https://example.com/page\x07visit example\x1b]8;;\x07',
      );
      expect(collectRecognizers(tester), hasLength(1));

      // 切换到选择模式: 选择模式下不生成 recognizer，因此全部销毁
      await tester.pumpWidget(
        buildAnsiLinkSubject(
          harness,
          text: '\x1b]8;;https://example.com/page\x07visit example\x1b]8;;\x07',
          mode: TerminalMode.select,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(collectRecognizers(tester), isEmpty);
    });
  });
}
