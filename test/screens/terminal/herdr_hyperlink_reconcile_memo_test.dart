import 'package:flutter_muxpod/screens/terminal/widgets/herdr_hyperlink_reconciler.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// [HerdrHyperlinkReconcileMemo]（输入相同则返回上次结果）的
/// 单元测试。
///
/// `reconcileHerdrHyperlinks` 本身（抑制规则的应用结果）已在
/// `herdr_hyperlink_reconciler_test.dart` 中验证，这里只
/// 覆盖记忆化契约（相同输入 → 同一实例、输入变化则重新计算），
/// 不涉及其他内容。
void main() {
  String fingerprintOf(String displayText) =>
      HerdrRowFingerprint.rowFingerprint(displayText)!;

  PaneHyperlinks hyperlinksFor(String text, {String url = 'https://a/'}) =>
      PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 1,
        links: [
          PaneHyperlink(
            url: url,
            ranges: const [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: fingerprintOf(text)},
      );

  test(
    '输入相同（bodyLines identity、hyperlinks 一致、paneWidth、paneHeight）时返回同一实例',
    () {
      final parser = AnsiParser();
      final memo = HerdrHyperlinkReconcileMemo();
      final bodyLines = parser.parseLines('click here for more');
      final hyperlinks = hyperlinksFor('click here for more');

      final first = memo.reconcile(
        bodyLines: bodyLines,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
        paneHeight: 24,
      );
      final second = memo.reconcile(
        bodyLines: bodyLines,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
        paneHeight: 24,
      );

      expect(identical(first, second), isTrue);
      expect(identical(first[0], second[0]), isTrue);
    },
  );

  test('hyperlinks 值相同但为不同实例时（经 paneHyperlinksEquals）返回同一结果', () {
    final parser = AnsiParser();
    final memo = HerdrHyperlinkReconcileMemo();
    final bodyLines = parser.parseLines('click here for more');

    final first = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinksFor('click here for more'),
      paneWidth: 80,
      paneHeight: 24,
    );
    // 内容相同但实例不同的 PaneHyperlinks。
    final second = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinksFor('click here for more'),
      paneWidth: 80,
      paneHeight: 24,
    );

    expect(identical(first, second), isTrue);
  });

  test('仅 hyperlinks 的 url 变化时返回新结果', () {
    final parser = AnsiParser();
    final memo = HerdrHyperlinkReconcileMemo();
    final bodyLines = parser.parseLines('click here for more');

    final first = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinksFor('click here for more', url: 'https://a/'),
      paneWidth: 80,
      paneHeight: 24,
    );
    final second = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinksFor('click here for more', url: 'https://b/'),
      paneWidth: 80,
      paneHeight: 24,
    );

    expect(identical(first, second), isFalse);
    expect(
      first[0].segments.where((s) => s.url != null).single.url,
      'https://a/',
    );
    expect(
      second[0].segments.where((s) => s.url != null).single.url,
      'https://b/',
    );
  });

  test('bodyLines 变化（不同实例）时重新计算', () {
    final parser = AnsiParser();
    final memo = HerdrHyperlinkReconcileMemo();
    final hyperlinks = hyperlinksFor('click here for more');

    final first = memo.reconcile(
      bodyLines: parser.parseLines('click here for more'),
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 80,
      paneHeight: 24,
    );
    // 内容是相同字符串，但再次调用 parseLines 会得到不同实例的
    // List<ParsedLine>（行内容本身可能仍命中上次缓存，
    // 但返回的 List 实例是新的）。
    final second = memo.reconcile(
      bodyLines: parser.parseLines('click here for more'),
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 80,
      paneHeight: 24,
    );

    // List 本身是新实例（因为 bodyLines 的 identity 变了，
    // 记忆未命中），但内容上是相同的叠加结果。
    expect(identical(first, second), isFalse);
    expect(
      second[0].segments.where((s) => s.url != null).single.url,
      'https://a/',
    );
  });

  test('paneWidth 变化时重新计算', () {
    final parser = AnsiParser();
    final memo = HerdrHyperlinkReconcileMemo();
    final bodyLines = parser.parseLines('click here for more');
    final hyperlinks = hyperlinksFor('click here for more');

    final first = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 80,
      paneHeight: 24,
    );
    final second = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 100,
      paneHeight: 24,
    );

    expect(identical(first, second), isFalse);
  });

  test('paneHeight 变化时重新计算', () {
    final parser = AnsiParser();
    final memo = HerdrHyperlinkReconcileMemo();
    final bodyLines = parser.parseLines('click here for more');
    final hyperlinks = hyperlinksFor('click here for more');

    final first = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 80,
      paneHeight: 24,
    );
    final second = memo.reconcile(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: 80,
      paneHeight: 30,
    );

    expect(identical(first, second), isFalse);
  });
}
