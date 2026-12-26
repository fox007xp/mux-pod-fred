/// scrollback_link_cache.dart 的测试。
library;

import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('初始状态为空', () {
    final cache = ScrollbackLinkCache();
    expect(cache.identity, isNull);
    expect(cache.generation, isNull);
    expect(cache.linksByBodyLine, isEmpty);
    expect(cache.lastK, isNull);
    expect(cache.lastFrameRows, isNull);
    expect(cache.hasFetched(0), isFalse);
    expect(cache.revision, 0);
  });

  test('applyWindowResult 的 frameRows 为正值时更新 lastFrameRows'
      '（helper 优先使用真实 pty 尺寸，该值用于估算下一次的'
      '窗口平铺（R）。机制与 lastK 相同）', () {
    final cache = ScrollbackLinkCache();
    final idA = Object();
    cache.resetIfNeeded(identity: idA, generation: 1);

    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: 17,
    );
    expect(cache.lastFrameRows, 17);
    expect(cache.revision, 2); // resetIfNeeded(1) + 本次更新(1)

    // 复用同一个 offsetFromBottom，让 revision 的增量只来自 frameRows 的
    // 变化（因为新增 offset 本身也会计入 changed
    // ）。0 以下或 null 视为「未知」，保留上一次的值。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: 0,
    );
    expect(cache.lastFrameRows, 17);
    expect(cache.revision, 2); // 无变化

    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: null,
    );
    expect(cache.lastFrameRows, 17);
    expect(cache.revision, 2); // 无变化

    // 换成新值时更新，revision 也会增加。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: 22,
    );
    expect(cache.lastFrameRows, 22);
    expect(cache.revision, 3);
  });

  test('lastFrameRows 会被 resetIfNeeded、clear 重置', () {
    final cache = ScrollbackLinkCache();
    final idA = Object();
    final idB = Object();
    cache.resetIfNeeded(identity: idA, generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: 17,
    );
    expect(cache.lastFrameRows, 17);

    cache.resetIfNeeded(identity: idB, generation: 1);
    expect(cache.lastFrameRows, isNull);

    cache.resetIfNeeded(identity: idB, generation: 2);
    cache.applyWindowResult(
      generation: 2,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
      frameRows: 30,
    );
    expect(cache.lastFrameRows, 30);

    cache.clear();
    expect(cache.lastFrameRows, isNull);
  });

  test('只有 identity、generation 之一变化时 resetIfNeeded 才丢弃缓存', () {
    final cache = ScrollbackLinkCache();
    final idA = Object();
    final idB = Object();

    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
    );
    // generation 未设置（null）时的 applyWindowResult 会被忽略
    // （前提是先调用 resetIfNeeded，所以这里仍为空）。
    expect(cache.linksByBodyLine, isEmpty);

    cache.resetIfNeeded(identity: idA, generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
      k: 2,
    );
    expect(cache.identity, same(idA));
    expect(cache.generation, 1);
    expect(cache.linksByBodyLine[0], isNotEmpty);
    expect(cache.hasFetched(0), isTrue);
    expect(cache.lastK, 2);

    // identity、generation 都相同时不丢弃（幂等）。
    cache.resetIfNeeded(identity: idA, generation: 1);
    expect(cache.linksByBodyLine[0], isNotEmpty);

    // generation 相同但 identity 变化
    // （重建 controller、重连时编号偶然一致的情况）
    // → 丢弃。
    cache.resetIfNeeded(identity: idB, generation: 1);
    expect(cache.identity, same(idB));
    expect(cache.generation, 1);
    expect(cache.linksByBodyLine, isEmpty);
    expect(cache.hasFetched(0), isFalse);
    expect(cache.lastK, isNull);

    // identity 相同但 generation 变化 → 丢弃。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
    );
    cache.resetIfNeeded(identity: idB, generation: 2);
    expect(cache.identity, same(idB));
    expect(cache.generation, 2);
    expect(cache.linksByBodyLine, isEmpty);
  });

  test('resetIfNeeded 不会因分别创建的同值 identity（record）而丢弃缓存'
      '（生产环境的 HerdrTargetIdentity 每次调用都会'
      '新建 record 实例，所以不能用 identical）', () {
    final cache = ScrollbackLinkCache();
    // 生产环境的 HerdrTargetIdentity（herdr_types.dart）是
    // ({HerdrSnapshotCache cache, int epoch, String? paneId}) 形式的 record，
    // HerdrController.captureIdentity() 每次调用都会新建实例
    // （内容相同但 identical 为 false）。这里每次都新建具有相同特征
    // （内部引用字段 + 标量值）的 record 来复现。
    final sharedCacheRef = Object();
    ({Object cache, int epoch}) captureIdentity() =>
        (cache: sharedCacheRef, epoch: 1);

    final before = captureIdentity();
    final after = captureIdentity();
    // 是不同实例但值相等（record 的结构相等性）。
    expect(identical(before, after), isFalse);
    expect(before == after, isTrue);

    cache.resetIfNeeded(identity: before, generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
    );
    expect(cache.linksByBodyLine[0], isNotEmpty);

    // 用分别创建的同值 identity（`after`）调用 resetIfNeeded 也不会
    // 丢弃（因为用 == 比较。若用 identical，生产环境每次都会丢弃，
    // 缓存就失效了）。
    cache.resetIfNeeded(identity: after, generation: 1);
    expect(cache.linksByBodyLine[0], isNotEmpty, reason: '同值 identity 不会导致丢弃');
  });

  test('只有内容真正变化时 revision 才增加（显示侧的 memo 键。重复应用相同结果不加）', () {
    final cache = ScrollbackLinkCache();
    final idA = Object();
    expect(cache.revision, 0);

    // generation 未设置时的 applyWindowResult 会被忽略（无变化）。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: const {},
    );
    expect(cache.revision, 0);

    cache.resetIfNeeded(identity: idA, generation: 1); // 确实发生了切换
    expect(cache.revision, 1);

    // identity、generation 都相同时无变化（幂等）。
    cache.resetIfNeeded(identity: idA, generation: 1);
    expect(cache.revision, 1);

    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
      k: 0,
    );
    expect(cache.revision, 2);

    // 重复应用相同 offset、相同内容（值相等的 HerdrHyperlinkRange）、相同 k
    // 也不会有变化
    // （重复应用相同结果时不增加）。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
      k: 0,
    );
    expect(cache.revision, 2);

    // generation 不一致时被忽略（无变化）。
    cache.applyWindowResult(
      generation: 2,
      offsetFromBottom: 1,
      linksByBodyLine: const {},
    );
    expect(cache.revision, 2);

    // 其他窗口的结果被追加进来（有变化）。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 20,
      linksByBodyLine: {
        5: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'b')],
      },
      k: 0,
    );
    expect(cache.revision, 3);

    cache.clear(); // 之前有内容，所以有变化
    expect(cache.revision, 4);

    // 空状态下的 clear 无变化。
    cache.clear();
    expect(cache.revision, 4);
  });

  test('generation 不一致时 applyWindowResult 被忽略', () {
    final cache = ScrollbackLinkCache();
    cache.resetIfNeeded(identity: Object(), generation: 1);
    cache.applyWindowResult(
      generation: 2, // 旧的/其他世代的结果
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
    );
    expect(cache.linksByBodyLine, isEmpty);
    expect(cache.hasFetched(0), isFalse);
  });

  test('clear 丢弃全部内容', () {
    final cache = ScrollbackLinkCache();
    cache.resetIfNeeded(identity: Object(), generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
      k: 1,
    );

    cache.clear();

    expect(cache.identity, isNull);
    expect(cache.generation, isNull);
    expect(cache.linksByBodyLine, isEmpty);
    expect(cache.hasFetched(0), isFalse);
    expect(cache.lastK, isNull);
  });

  test('linksByBodyLine 返回 unmodifiable view', () {
    final cache = ScrollbackLinkCache();
    cache.resetIfNeeded(identity: Object(), generation: 1);
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 0,
      linksByBodyLine: {
        0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'a')],
      },
    );
    expect(() => cache.linksByBodyLine[1] = const [], throwsUnsupportedError);
  });

  test('truncated 的窗口不标记为已获取（保留为待重新获取），但链接会被收入', () {
    final cache = ScrollbackLinkCache();
    cache.resetIfNeeded(identity: Object(), generation: 1);
    const range = HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u');

    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 5,
      linksByBodyLine: const {
        2: [range],
      },
      truncated: true,
    );
    expect(cache.hasFetched(5), isFalse);
    expect(cache.linksByBodyLine[2], [range]);

    // 同一 offset 在非 truncated 状态下到达时就标记为已获取。
    cache.applyWindowResult(
      generation: 1,
      offsetFromBottom: 5,
      linksByBodyLine: const {},
    );
    expect(cache.hasFetched(5), isTrue);
  });
}
