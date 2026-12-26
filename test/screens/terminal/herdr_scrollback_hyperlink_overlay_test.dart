import 'package:flutter_muxpod/screens/terminal/widgets/herdr_scrollback_hyperlink_overlay.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_muxpod/services/terminal/ansi_parser.dart';
import 'package:flutter_test/flutter_test.dart';

/// herdr_scrollback_hyperlink_overlay.dart 的测试。
///
/// [overlayHerdrHyperlinks] 本身（抑制规则应用结果、列 → 字符偏移转换）
/// 已在 herdr_hyperlink_overlay_test.dart 验证过，这里只针对
/// [overlayScrollbackHyperlinks] 的快照一致性守卫（比对显示侧 identity 与 generation）
/// 以及 [HerdrScrollbackHyperlinkMemo] 的记忆化契约。
void main() {
  final parser = AnsiParser();
  const bodyText = 'click here for more';

  List<ParsedLine> parsedLinesOf(String text) => parser.parseLines(text);

  ScrollbackLinkCache cacheWithLink({
    required Object identity,
    required int generation,
    String url = 'https://a/',
  }) {
    final cache = ScrollbackLinkCache();
    cache.resetIfNeeded(identity: identity, generation: generation);
    cache.applyWindowResult(
      generation: generation,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: [HerdrHyperlinkRange(startCol: 6, endCol: 9, url: url)],
      },
    );
    return cache;
  }

  group('overlayScrollbackHyperlinks', () {
    test('cache 为 null 时不叠加链接', () {
      final bodyLines = parsedLinesOf(bodyText);
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: null,
        currentSnapshotIdentity: (identity: Object(), generation: 1),
      );
      expect(identical(result, bodyLines), isTrue);
    });

    test('cache.generation 尚未拉取到（null）时不叠加链接', () {
      final bodyLines = parsedLinesOf(bodyText);
      final cache = ScrollbackLinkCache();
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: Object(), generation: 1),
      );
      expect(identical(result, bodyLines), isTrue);
    });

    test('currentSnapshotIdentity 为 null 时不叠加链接', () {
      final idA = Object();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(identity: idA, generation: 1);
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: null,
      );
      expect(identical(result, bodyLines), isTrue);
    });

    test(
      'cache.generation 与 currentSnapshotIdentity.generation 不一致时不叠加（即使 identity 一致）',
      () {
        final idA = Object();
        final bodyLines = parsedLinesOf(bodyText);
        // cache 里存的是 generation 1 快照的结果，但显示侧已经切到
        // generation 2（快照替换后缓存里只有旧世代的结果）。
        final cache = cacheWithLink(identity: idA, generation: 1);
        final result = overlayScrollbackHyperlinks(
          bodyLines: bodyLines,
          parser: parser,
          cache: cache,
          currentSnapshotIdentity: (identity: idA, generation: 2),
        );
        expect(identical(result, bodyLines), isTrue);
      },
    );

    test('generation 相同但 identity 不同时不叠加（防止控制器重建/重连导致编号撞车）', () {
      final idA = Object();
      final idB = Object();
      final bodyLines = parsedLinesOf(bodyText);
      // cache 持有 identity=idA、generation=1 的结果，显示侧则保持相同的
      // generation 编号但 identity 换成了另一个对象
      //（模拟控制器重建或重连时编号碰巧相同的情况）。
      final cache = cacheWithLink(identity: idA, generation: 1);
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idB, generation: 1),
      );
      expect(identical(result, bodyLines), isTrue);
    });

    test('identity 与 generation 都一致时叠加链接', () {
      final idA = Object();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(
        identity: idA,
        generation: 1,
        url: 'https://example.com/',
      );
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 1),
      );
      expect(identical(result, bodyLines), isFalse);
      expect(
        result[0].segments.where((s) => s.url != null).single.url,
        'https://example.com/',
      );
    });

    test('分别创建的等值 identity（record，与生产环境 HerdrTargetIdentity 特性一致）'
        '也支持叠加', () {
      // 生产环境的 HerdrController.captureIdentity() 每次调用都会新建
      // record 实例（即使字段值相同，identical 也是 false）。验证在 cache 构建时
      // 与 currentSnapshotIdentity 分别创建的等值 identity 也能正常叠加链接。
      final sharedCacheRef = Object();
      ({Object cache, int epoch}) captureIdentity() =>
          (cache: sharedCacheRef, epoch: 1);

      final cacheIdentity = captureIdentity();
      final currentIdentity = captureIdentity();
      expect(identical(cacheIdentity, currentIdentity), isFalse);
      expect(cacheIdentity == currentIdentity, isTrue);

      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(
        identity: cacheIdentity,
        generation: 1,
        url: 'https://example.com/',
      );
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: currentIdentity, generation: 1),
      );

      expect(identical(result, bodyLines), isFalse);
      expect(
        result[0].segments.where((s) => s.url != null).single.url,
        'https://example.com/',
      );
    });

    test('linksByBodyLine 为空时原样返回 bodyLines', () {
      final idA = Object();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = ScrollbackLinkCache();
      cache.resetIfNeeded(identity: idA, generation: 1); // 还没有已拉取的窗口结果
      final result = overlayScrollbackHyperlinks(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 1),
      );
      expect(identical(result, bodyLines), isTrue);
    });
  });

  group('HerdrScrollbackHyperlinkMemo', () {
    test(
      '相同输入（bodyLines 实例、identity、generation、revision、currentIdentity、currentGeneration 均相同）返回同一实例',
      () {
        final idA = Object();
        final memo = HerdrScrollbackHyperlinkMemo();
        final bodyLines = parsedLinesOf(bodyText);
        final cache = cacheWithLink(identity: idA, generation: 1);
        final snapshotIdentity = (identity: idA, generation: 1);

        final first = memo.overlay(
          bodyLines: bodyLines,
          parser: parser,
          cache: cache,
          currentSnapshotIdentity: snapshotIdentity,
        );
        final second = memo.overlay(
          bodyLines: bodyLines,
          parser: parser,
          cache: cache,
          currentSnapshotIdentity: snapshotIdentity,
        );

        expect(identical(first, second), isTrue);
      },
    );

    test('cache.revision 变化（收到新窗口结果）时重新计算', () {
      final idA = Object();
      final memo = HerdrScrollbackHyperlinkMemo();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(identity: idA, generation: 1);
      final snapshotIdentity = (identity: idA, generation: 1);

      final first = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: snapshotIdentity,
      );

      // 在相同 generation 下又收到另一个窗口的结果
      //（此时 ScrollbackLinkCache.revision 递增）。
      cache.applyWindowResult(
        generation: 1,
        offsetFromBottom: 5,
        linksByBodyLine: {
          1: const [HerdrHyperlinkRange(startCol: 0, endCol: 2, url: 'c')],
        },
      );

      final second = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: snapshotIdentity,
      );

      expect(identical(first, second), isFalse);
    });

    test('cache.identity 与 cache.generation 变化（替换快照）时重新计算', () {
      final idA = Object();
      final idB = Object();
      final memo = HerdrScrollbackHyperlinkMemo();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(identity: idA, generation: 1);

      final first = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 1),
      );

      cache.resetIfNeeded(identity: idB, generation: 2); // 作废旧数据并切换

      final second = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idB, generation: 2),
      );

      expect(identical(first, second), isFalse);
      // generation 2 还没有拉取结果，因此保留原文。
      expect(identical(second, bodyLines), isTrue);
    });

    test('仅 currentSnapshotIdentity.generation 变化（显示侧领先缓存进入新世代）时重新计算', () {
      final idA = Object();
      final memo = HerdrScrollbackHyperlinkMemo();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(identity: idA, generation: 1);

      final first = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 1),
      );
      expect(identical(first, bodyLines), isFalse); // 世代一致因此成功叠加

      // cache 仍停留在 generation 1，而显示侧已进入 generation 2
      //（从这一刻起不能再叠加旧链接）。
      final second = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 2),
      );

      expect(identical(second, bodyLines), isTrue); // 已无法叠加
    });

    test('仅 currentSnapshotIdentity.identity 变化（未跨 generation 的重连）时重新计算', () {
      final idA = Object();
      final idB = Object();
      final memo = HerdrScrollbackHyperlinkMemo();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(identity: idA, generation: 1);

      final first = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idA, generation: 1),
      );
      expect(identical(first, bodyLines), isFalse); // 世代一致因此成功叠加

      // cache.generation 仍为 1，但显示侧的 identity 已变成另一个对象
      //（发生重连但 generation 没变）。
      final second = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: (identity: idB, generation: 1),
      );

      expect(identical(second, bodyLines), isTrue); // 已无法叠加
    });

    test('bodyLines 实例变化时重新计算', () {
      final idA = Object();
      final memo = HerdrScrollbackHyperlinkMemo();
      final cache = cacheWithLink(
        identity: idA,
        generation: 1,
        url: 'https://example.com/',
      );
      final snapshotIdentity = (identity: idA, generation: 1);

      final first = memo.overlay(
        bodyLines: parsedLinesOf(bodyText),
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: snapshotIdentity,
      );
      final second = memo.overlay(
        bodyLines: parsedLinesOf(bodyText),
        parser: parser,
        cache: cache,
        currentSnapshotIdentity: snapshotIdentity,
      );

      expect(identical(first, second), isFalse);
      expect(
        second[0].segments.where((s) => s.url != null).single.url,
        'https://example.com/',
      );
    });

    test('分别创建的等值 identity（record）同样叠加（'
        '记忆化键按 == 比较，即使触发重算结果也会一致叠加）', () {
      final sharedCacheRef = Object();
      ({Object cache, int epoch}) captureIdentity() =>
          (cache: sharedCacheRef, epoch: 1);

      final memo = HerdrScrollbackHyperlinkMemo();
      final bodyLines = parsedLinesOf(bodyText);
      final cache = cacheWithLink(
        identity: captureIdentity(),
        generation: 1,
        url: 'https://example.com/',
      );

      final result = memo.overlay(
        bodyLines: bodyLines,
        parser: parser,
        cache: cache,
        // 与构建 cache 时不同实例的 identity（等价于生产环境 getter
        // 每次调用都返回新 record 实例的情况）。
        currentSnapshotIdentity: (identity: captureIdentity(), generation: 1),
      );

      expect(identical(result, bodyLines), isFalse);
      expect(
        result[0].segments.where((s) => s.url != null).single.url,
        'https://example.com/',
      );
    });
  });
}
