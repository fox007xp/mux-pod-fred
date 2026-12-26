import 'package:flutter/material.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ansi_link_tap_harness.dart';

/// herdr OSC 8 超链接（普通显示）的 widget 测试。
///
/// 验证经 [PaneHyperlinks] 叠加的链接（不是解析器来源的 `\x1b]8;;`）
/// 会原样走既有的单一路径（recognizer → onLinkTap → shell 协调器 →
/// 确认弹窗 → url_launcher）。
///
/// OS 侧限制（AndroidManifest queries、是否有浏览器）不在验证范围
/// （MethodChannel mock 无法复现，靠真机确认补足）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bodyText = 'click here for more';

  PaneHyperlinks buildHyperlinks({
    required String url,
    int startCol = 6,
    int endCol = 9,
  }) => PaneHyperlinks(
    frameWidth: 80,
    frameHeight: 1,
    links: [
      PaneHyperlink(
        url: url,
        ranges: [
          PaneHyperlinkRange(row: 0, startCol: startCol, endCol: endCol),
        ],
      ),
    ],
    rowFingerprints: {0: HerdrRowFingerprint.rowFingerprint(bodyText)!},
  );

  group('普通模式（经 herdrHyperlinks）', () {
    testWidgets('点击链接 → 确认弹窗显示 herdr 来源 URL → 打开 → 外部启动', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: bodyText,
        herdrHyperlinks: buildHyperlinks(url: 'https://example.com/herdr'),
      );

      await tapLinkText(tester, 'here');
      await tester.pumpAndSettle();

      expect(harness.terminalTaps, 0);
      expect(find.text('Open Link?'), findsOneWidget);
      expect(harness.canLaunches, isEmpty);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(harness.canLaunches, hasLength(1));
      final launches = harness.launches.toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://example.com/herdr',
      );
    });

    testWidgets('用只有链接变化的 herdrHyperlinks 重建时会使用新的 URL', (tester) async {
      final harness = AnsiLinkTapHarness();
      mockUrlLauncher(tester, harness);

      Widget subject(String url) => buildAnsiLinkSubject(
        harness,
        text: bodyText,
        herdrHyperlinks: buildHyperlinks(url: url),
      );

      await tester.pumpWidget(subject('https://example.com/first'));
      await tester.pumpAndSettle();

      // 模拟正文（文本）不变、只有 herdrHyperlinks 的 URL 变化的 poll
      // （只有链接发生变化的 poll）。
      await tester.pumpWidget(subject('https://example.com/second'));
      await tester.pumpAndSettle();

      await tapLinkText(tester, 'here');
      await tester.pumpAndSettle();

      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final launches = harness.launches.toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://example.com/second',
      );
    });
  });

  group('选择模式（select、滚动模式）', () {
    testWidgets('即使 herdrHyperlinks 非 null，也不做普通显示的叠加', (tester) async {
      final harness = await pumpAnsiLinkTerminal(
        tester,
        text: bodyText,
        mode: TerminalMode.select,
        herdrHyperlinks: buildHyperlinks(url: 'https://example.com/herdr'),
      );

      // select 模式会切换到文本选择（SelectionArea），因此根本不会走普通
      // 模式的 recognizer 点击路径。这里用弹窗不显示来确认「herdr 的
      // 链接没有被叠加、确认弹窗不会出现」
      // （select 模式按既有设计也不放置外层 onTap）。
      await tester.tap(find.textContaining('click here for more'));
      await tester.pumpAndSettle();

      expect(find.text('Open Link?'), findsNothing);
      expect(harness.launches, isEmpty);
      expect(harness.tappedUrls, isEmpty);
    });
  });

  group('与既有 OSC 8（解析器来源）的共存', () {
    testWidgets('herdrHyperlinks 为 null 时只显示原有的 OSC 8 链接（既有行为）', (
      tester,
    ) async {
      const linkText =
          '\x1b]8;;https://example.com/parser\x07visit example\x1b]8;;\x07';
      final harness = await pumpAnsiLinkTerminal(tester, text: linkText);

      await tapLinkText(tester, 'visit example');
      await tester.pumpAndSettle();

      expect(find.text('Open Link?'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final launches = harness.launches.toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://example.com/parser',
      );
    });
  });
}
