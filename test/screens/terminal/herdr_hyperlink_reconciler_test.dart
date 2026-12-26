import 'package:flutter_muxpod/screens/terminal/widgets/herdr_hyperlink_reconciler.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试用: 直接用生产实现（[HerdrRowFingerprint]）计算正文的行指纹
/// （不是重新实现算法，而是为了让测试意图
/// 更易读的一层薄封装）。
String _fingerprintOf(String displayText) {
  final fp = HerdrRowFingerprint.rowFingerprint(displayText);
  if (fp == null) {
    throw ArgumentError('empty displayText is not supported in this helper');
  }
  return fp;
}

/// 测试用: 用真实的 [AnsiParser.parseLines] 解析多行文本并返回
/// （[reconcileHerdrHyperlinks] 在 overlay 路径上假定传入的是 "AnsiLineParser
/// 返回的已知行"。若直接传手工构造的 `ParsedLine`，
/// 会触发 `overlayLineLinks` 里的 `contains(line)` assert）。
List<ParsedLine> _linesOf(AnsiParser parser, List<String> texts) =>
    parser.parseLines(texts.join('\n'));

void main() {
  group('reconcileHerdrHyperlinks', () {
    test('hyperlinks 为 null 时原样返回正文', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['hello world']);
      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: null,
        paneWidth: 80,
      );
      expect(identical(result, body), isTrue);
    });

    test('links 为空时原样返回正文', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['hello world']);
      final hyperlinks = PaneHyperlinks(frameWidth: 80, frameHeight: 1);
      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );
      expect(identical(result, body), isTrue);
    });

    test('frameWidth 为 0 以下（损坏数据）的窗口抑制全部链接'
        '（helper 优先使用真实 pty 尺寸，所以不看与请求宽度是否一致，'
        '只检查 frameWidth 是否合理）', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['click here now']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 0,
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: _fingerprintOf('click here now')},
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );

      expect(identical(result, body), isTrue);
    });

    test('frameWidth 与请求宽度（max(paneWidth,80)）不同时，只要 fingerprint '
        '一致就会输出链接（helper 优先使用真实 pty 尺寸，'
        '与请求宽度不一致本身不构成抑制理由）', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['click here now']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 100, // paneWidth=80 → 与请求宽度 80 不一致
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: _fingerprintOf('click here now')},
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );

      expect(identical(result, body), isFalse);
      final linked = result[0].segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.url, 'https://example.com/');
    });

    test('paneWidth=54、frameWidth=80 不会被抑制'
        '（只要 fingerprint 一致，宽度数值本身无关）', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['click here now']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 80, // 与 max(54,80)=80 一致
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: _fingerprintOf('click here now')},
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 54,
      );

      expect(identical(result, body), isFalse);
      final linked = result[0].segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, 'here');
      expect(linked.single.url, 'https://example.com/');
    });

    test('paneWidth=54、frameWidth=54 不会被抑制（对照。即使与请求宽度 '
        'max(54,80)=80 不一致，只要 fingerprint 一致，'
        'helper 用真实 pty 尺寸（54）返回也没问题）', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['click here now']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 54, // 真实 pty 尺寸（helper 优先使用的宽度）
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: _fingerprintOf('click here now')},
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 54,
      );

      expect(identical(result, body), isFalse);
      final linked = result[0].segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.url, 'https://example.com/');
    });

    test('paneWidth=54、frameWidth=54 时，只有实际换行不同、正文与 '
        'frame 内容不一致的行才按行抑制（helper 优先使用真实 pty '
        '尺寸（较窄宽度）的动机本身: 宽度不同，'
        '同一逻辑行的换行也会变化，行内容就不再与正文一致。'
        '这里确认的是：通过结果上出现的 fingerprint 不一致来 '
        '做故障安全抑制，而不是宽度不一致本身。行对齐本身靠 '
        'row0-2 的一致（min(3,4)=3 票）成立，只有 row3 被排除，'
        '也就是说这是按行抑制而非整窗抑制，用 row0 的 '
        '链接仍然保留来证明）', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, [
        'anchor0 unchanged',
        'anchor1 unchanged',
        'anchor2 unchanged',
        'click here now for more info',
      ]);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 54,
        frameHeight: 4,
        links: const [
          PaneHyperlink(
            url: 'https://survives.example/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 6)],
          ),
          PaneHyperlink(
            url: 'https://suppressed.example/',
            ranges: [PaneHyperlinkRange(row: 3, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {
          0: _fingerprintOf('anchor0 unchanged'),
          1: _fingerprintOf('anchor1 unchanged'),
          2: _fingerprintOf('anchor2 unchanged'),
          // row3 实际上是按另一个宽度换行后的内容（与正文的 row3
          // 不一致。模拟宽度不一致体现为换行差异）。
          3: _fingerprintOf('click here now for more info and beyond'),
        },
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 54,
      );

      // 对齐（k=0）靠 row0-2 的一致（3 票、满足 min(3,4)=3）成立
      // （不是整窗抑制）。row3 有链接，但因指纹
      // 不一致而被按行排除。row0 的链接仍然保留。
      expect(identical(result, body), isFalse);
      final linkedRow0 = result[0].segments
          .where((s) => s.url != null)
          .toList();
      expect(linkedRow0, hasLength(1));
      expect(linkedRow0.single.url, 'https://survives.example/');
      final linkedRow3 = result[3].segments
          .where((s) => s.url != null)
          .toList();
      expect(linkedRow3, isEmpty);
    });

    test('无法对齐（指纹不一致）的窗口抑制全部链接', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['completely different content here']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 4)],
          ),
        ],
        rowFingerprints: {0: 'deadbeefdeadbeef'}, // 与正文不一致的哈希
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );

      expect(identical(result, body), isTrue);
    });

    test('对齐成功时，链接会叠加到对应的行上', () {
      final parser = AnsiParser();
      final body = _linesOf(parser, ['click here for more']);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 1,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {0: _fingerprintOf('click here for more')},
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );

      expect(identical(result, body), isFalse);
      final linked = result[0].segments.where((s) => s.url != null).toList();
      expect(linked, hasLength(1));
      expect(linked.single.text, 'here');
      expect(linked.single.url, 'https://example.com/');
    });

    test('对齐后若某行指纹不一致，只抑制该行', () {
      // body 2 行。frame 也是 2 行，整体上对齐（k=0）成立，但
      // 带链接的那一行 (row 1) 的指纹与正文不一致，
      // 属于这种情况（模拟期间只有该行被改写）。
      final parser = AnsiParser();
      final body = _linesOf(parser, [
        'anchor line unchanged',
        'click here for more',
      ]);
      final hyperlinks = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 2,
        links: const [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 1, startCol: 6, endCol: 9)],
          ),
        ],
        rowFingerprints: {
          0: _fingerprintOf('anchor line unchanged'),
          1: 'deadbeefdeadbeef', // 与正文的 row1 不一致
        },
      );

      final result = reconcileHerdrHyperlinks(
        bodyLines: body,
        parser: parser,
        hyperlinks: hyperlinks,
        paneWidth: 80,
      );

      // row0 参与对齐的多数表决，但它没有链接，所以外观上
      // 不变。row1 有链接，但因指纹不一致
      // 被抑制。结果是整段正文没有变化（同一实例）。
      expect(identical(result, body), isTrue);
    });
  });
}
