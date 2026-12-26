import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';

void main() {
  group('HerdrRowFingerprint（共享测试向量）', () {
    // 验证与 Rust 端 tools/herdr-caret-helper/src/tracker.rs::row_fingerprint
    // 计算出的指纹值逐字节一致，共用同一份测试向量文件。
    final vectorsFile = File(
      'tools/herdr-caret-helper/testdata/fingerprint_vectors.json',
    );

    test('共享测试向量的全部用例都与 Rust 实现结果一致', () {
      final raw = vectorsFile.readAsStringSync();
      final vectors = jsonDecode(raw) as List<dynamic>;
      expect(vectors, isNotEmpty);

      for (final entry in vectors) {
        final map = entry as Map<String, dynamic>;
        final caseName = map['case'] as String;
        final displayText = map['displayText'] as String;
        final expected = map['fingerprint'] as String?;

        final actual = HerdrRowFingerprint.rowFingerprint(displayText);
        expect(
          actual,
          expected,
          reason: 'case "$caseName"  中 displayText=$displayText 指纹不匹配',
        );
      }
    });

    test('符合公认的 FNV-1a-64 标准参考向量', () {
      // http://www.isthe.com/chongo/tech/comp/fnv/（与 Rust 侧测试相同的参考值）。
      expect(
        HerdrRowFingerprint.fnv1a64Hex(utf8.encode('')),
        'cbf29ce484222325',
      );
      expect(
        HerdrRowFingerprint.fnv1a64Hex(utf8.encode('a')),
        'af63dc4c8601ec8c',
      );
      expect(
        HerdrRowFingerprint.fnv1a64Hex(utf8.encode('foobar')),
        '85944171f73967e8',
      );
    });

    test('只剔除行尾的半角空格，剔除后为空则返回 null', () {
      expect(HerdrRowFingerprint.rowFingerprint('   '), isNull);
      expect(HerdrRowFingerprint.rowFingerprint(''), isNull);
      expect(
        HerdrRowFingerprint.rowFingerprint('hello  '),
        HerdrRowFingerprint.rowFingerprint('hello'),
      );
      // 制表符不在剔除范围（只去掉半角空格）。
      expect(
        HerdrRowFingerprint.rowFingerprint('hello\t'),
        isNot(HerdrRowFingerprint.rowFingerprint('hello')),
      );
    });
  });

  group('alignFrameRowToBodyLine', () {
    test('k=0 且 a=0 末尾对齐时，帧行与正文行呈 1:1 对应关系', () {
      // L=5、R=5、a=0、k=0 → 呈恒等映射 r=i。
      for (var r = 0; r < 5; r++) {
        final i = alignFrameRowToBodyLine(
          frameRow: r,
          frameRows: 5,
          windowOffset: 0,
          bodyLineCount: 5,
          k: 0,
        );
        expect(i, r);
      }
    });

    test('偏移越界（经 k 修正后超出正文行数范围）时返回 null', () {
      final i = alignFrameRowToBodyLine(
        frameRow: 0,
        frameRows: 3,
        windowOffset: 0,
        bodyLineCount: 5,
        k: 100,
      );
      expect(i, isNull);
    });
  });

  group('resolveHerdrHyperlinkAlignment（多数決）', () {
    test('没有新输出滚动（k=0）时，由末尾匹配采用 k=0', () {
      final body = ['b0', 'b1', 'b2', 'b3', 'b4'];
      final frame = ['b0', 'b1', 'b2', 'b3', 'b4'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, 0);
    });

    test('读取正文后又滚出了 k 行新输出时，能通过多数表决正确推算 k', () {
      // body 读取时点: a,b,c,d,e,f,g,h（L=8）。
      // 之后新滚出 i、j 两行，帧（R=6、a=0）显示 e、f、g、h、i、j。
      // e、f、g、h 能在正文 body 中找到，由此多数表决得出 k=2。
      // i、j 不在正文中无法贡献票数（未匹配）。
      final body = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];
      final frame = ['e', 'f', 'g', 'h', 'i', 'j'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, 2);
    });

    test('末尾空行（指纹为 null）不参与投票', () {
      final body = ['b0', 'b1', 'b2', 'b3', 'b4'];
      // 末尾行为空行（模拟帧底部留有空白行的状态）。
      final frame = ['b0', 'b1', 'b2', 'b3', null];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      // 非空行数为 4，4 行全部投给 k=0，满足阈值
      // （≥50% 且 ≥ min(3,4)=3）且无并列第二名的条件。
      expect(result, isNotNull);
      expect(result!.k, 0);
    });

    test('在正文中出现 9 次及以上的行指纹不参与投票', () {
      // 在正文中放置 9 行 'rep'，剩下 1 行设为唯一内容。
      final body = List<String>.filled(9, 'rep') + ['unique4'];
      // 帧共 2 行：1 行 'rep' 加 1 行对应 'unique4' 的内容。
      // 'rep' 因出现超过 9 次被排除投票，只剩 'unique4'
      // 一方的 1 票参与表决。
      final frame = ['rep', 'unique4'];

      // 当 windowOffset=0、frameRows=2 时，帧第 0 行（'rep'）对应 d=1。
      // 帧第 1 行（'unique4'）对应 d=0，正文里的 'unique4' 位于下标 9。
      // k = i - (L-1-d) = 9 - (9-0) = 0 （L=10）。
      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      // 由于 'rep' 产生的多票已被排除，候选中只剩 'unique4'
      // 这 1 票。非空行数为 2、min(3,2)=2，1 票达不到
      // 票数阈值（top>=2），对齐失败返回 null。
      expect(result, isNull);
    });

    test('得票数过少（未达非空行数对应阈值）时结果被抑制', () {
      // 非空行 2 行中仅 1 行匹配正文 → top=1 < min(3,2)=2，被抑制。
      final body = ['x0', 'x1', 'match', 'x3'];
      final frame = ['match', 'nomatch'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('正文中相同内容多次出现产生多个 k 候选时，只要票数不并列就由多数表决决定', () {
      // 在正文的两个不同位置放置相同内容的行，使帧中的对应行
      // 能同时匹配上这两个位置。
      // body: ['same','x1','x2','same'] → 'same' 共出现 2 次（不到 9 次
      // 仍参与投票）。当帧中有 1 行匹配 'same' 时，正文中这两处
      // 出现位置会分别投给不同的 k 候选值。
      final body = ['same', 'x1', 'x2', 'same'];
      final frame = ['same', 'x1', 'x2'];

      // 帧第 0 行（'same'）同时匹配正文下标 0 和下标 3 →
      // 分别给两个不同的 k 候选各投 1 票。
      // 帧第 1 行（'x1'）匹配正文下标 1 → 给对应的 k 投 1 票。
      // 帧第 2 行（'x2'）匹配正文下标 2 → 给对应的 k 投 1 票。
      // windowOffset=0, frameRows=3: d(r)=2-r → r0:d2,r1:d1,r2:d0。
      // L=4，因此 L-1-d 分别为：r0→1、r1→2、r2→3。
      // row0: i=0→k=0-1=-1、i=3→k=3-1=2。
      // row1: i=1→k=1-2=-1。
      // row2: i=2→k=2-3=-1。
      // k=-1 得票：row0（i=0 那份）+row1+row2 = 3 票；k=2 得票：row0（i=3 那份）= 1 票。
      // 3 比 1 不并列，采用 k=-1（平票场景在下一个测试中
      // 用另一种数据布局单独验证）。
      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, -1);
    });

    test('当各候选得票完全相同时全部抑制（平票场景）', () {
      // 构造一种布局：帧的所有非空行在正文中都恰好
      // 以相同次数匹配到指向「不同 k」的位置。
      // 把正文设为两行重复模式（'p'、'q'），帧也设为 'p'、'q'
      // 两行，这样 'p' 在正文中多次出现且各自指向不同的 k
      // 票数。正文取 4 行是为了保持在 9 次阈值以内。
      final body = ['p', 'q', 'p', 'q'];
      final frame = ['p', 'q'];

      // windowOffset=0, frameRows=2: d(r)=1-r → r0:d1,r1:d0。L=4→L-1-d:
      // r0(d=1)→2, r1(d=0)→3。
      // row0='p'：正文 'p' 出现在下标 0、2 → k=0-2=-2 或 k=2-2=0。
      // row1='q'：正文 'q' 出现在下标 1、3 → k=1-3=-2 或 k=3-3=0。
      // k=-2 得票：row0(1)+row1(1)=2；k=0 得票：row0(1)+row1(1)=2。
      // 因票数平票而被抑制。
      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('当窗口完全落在正文范围之外时对齐失败（返回 null）', () {
      final body = ['b0', 'b1', 'b2'];
      final frame = ['nomatch0', 'nomatch1'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('当帧内非空行数为 0 时返回 null', () {
      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: ['b0', 'b1'],
        frameFingerprints: [null, null],
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('在正文中出现 8 次的行参与投票，9 次则被排除（仅改变重复次数，布局相同）', () {
      // 帧结构：3 行重复行 'rep' + 末尾 1 行唯一且能匹配正文的 'tailU'。
      // 'rep' 在正文中连续出现 8 或 9 次；末尾对齐行（d=0）'tailU'
      // 固定给 k=0 投 1 票。
      //
      // 8 次（少于 9 次）时：'rep' 参与投票，其与正文对角位置的匹配会给 k=0
      // 额外投 3 票使 k=0 共得 4 票（其它候选最多 3 票），凭唯一最高
      // 票数对齐成功。
      // 9 次：被完全排除投票，只剩 'tailU' 的 1 票，达不到 50% 阈值
      // （非空行 4，2*1<4），对齐失败。
      final frame = ['rep', 'rep', 'rep', 'tailU'];

      final body8 = List<String>.filled(8, 'rep') + ['tailU'];
      final result8 = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body8,
        frameFingerprints: frame,
        windowOffset: 0,
      );
      expect(result8, isNotNull);
      expect(result8!.k, 0);

      final body9 = List<String>.filled(9, 'rep') + ['tailU'];
      final result9 = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body9,
        frameFingerprints: frame,
        windowOffset: 0,
      );
      expect(result9, isNull);
    });

    test('50% 阈值的精确边界：非空行 8 得票 3 被抑制，非空行 6 得票 3 被采用', () {
      // 前 3 行 'm0'/'m1'/'m2' 与正文相同位置匹配（给 k=0 投 3 票），
      // 其余行是匹配不到任何正文行的唯一「噪声」指纹
      // （得 0 票，但计入非空行总数）。
      final body8 = ['m0', 'm1', 'm2', 'b3', 'b4', 'b5', 'b6', 'b7'];
      final frame8 = ['m0', 'm1', 'm2', 'n0', 'n1', 'n2', 'n3', 'n4'];
      final result8 = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body8,
        frameFingerprints: frame8,
        windowOffset: 0,
      );
      // 2*3=6 < 8，因此被抑制。
      expect(result8, isNull);

      final body6 = ['m0', 'm1', 'm2', 'b3', 'b4', 'b5'];
      final frame6 = ['m0', 'm1', 'm2', 'n0', 'n1', 'n2'];
      final result6 = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body6,
        frameFingerprints: frame6,
        windowOffset: 0,
      );
      // 2*3=6 >= 6 且 min(3,6)=3 <= 3，因此采用（k=0）。
      expect(result6, isNotNull);
      expect(result6!.k, 0);
    });

    test('仅因不满足 min(3, 非空行数) 条件而被抑制（非空行 4、得票 2）', () {
      // 满足 50% 条件（2*2=4>=4），但得票 2 不足 min(3,4)=3。
      final body = ['m0', 'm1', 'b2', 'b3'];
      final frame = ['m0', 'm1', 'n0', 'n1'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('即使 windowOffset（a）> 0 也能采用正确的 k（滚动模式窗口）', () {
      // 在 a=10、正文 50 行、帧 5 行对应正文下标 37..41 的布局下
      // 验证 k=2 被正确采用（窗口位于正文末尾之前的情况）。
      final body = List<String>.generate(50, (i) => 'r$i');
      final frame = ['r37', 'r38', 'r39', 'r40', 'r41'];

      final result = resolveHerdrHyperlinkAlignment(
        bodyFingerprints: body,
        frameFingerprints: frame,
        windowOffset: 10,
      );

      expect(result, isNotNull);
      expect(result!.k, 2);
    });
  });

  group('resolveHerdrHyperlinkAlignedLinks（frameWidth 校验、对齐与逐行抑制的组合逻辑）', () {
    test('frameWidth ≤ 0（数据损坏）时返回 null（对齐失败。'
        '因为 helper 优先采用真实 PTY 尺寸，不检查「与请求宽度一致」，'
        '只做 frameWidth 本身的有效性检查。即使指纹全部匹配，只要 frameWidth'
        '本身非法就抑制返回）', () {
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u')],
        },
        bodyFingerprints: ['line0'],
        frameFingerprints: ['line0'],
        frameWidth: 0,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('frameWidth 与请求宽度（expectedWidth）不一致时，只要 fingerprint'
        '匹配就不会被抑制'
        '（不检查「与请求宽度是否一致」）', () {
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u')],
        },
        bodyFingerprints: ['line0'],
        frameFingerprints: ['line0'],
        frameWidth: 100,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.linksByBodyLine[0]!.single.url, 'u');
    });

    test('无法对齐的窗口返回 null（对齐失败）', () {
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u')],
        },
        bodyFingerprints: ['line0'],
        frameFingerprints: ['completely-different'],
        frameWidth: 80,
        windowOffset: 0,
      );

      expect(result, isNull);
    });

    test('对齐成功时返回采用的 k 以及换算到正文行号后的链接列表', () {
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [
            HerdrHyperlinkRange(startCol: 6, endCol: 9, url: 'https://x/'),
          ],
        },
        bodyFingerprints: ['click here for more'],
        frameFingerprints: ['click here for more'],
        frameWidth: 80,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, 0);
      expect(result.linksByBodyLine.keys, [0]);
      expect(result.linksByBodyLine[0]!.single.url, 'https://x/');
    });

    test('对齐后若某行指纹与正文不一致，只剔除该行的链接', () {
      // row0–row2 与正文一致，凭这 3 票（非空行 4 时 min(3,4)=3）
      // 整体对齐成功（k=0）。row3 内容与对应正文行（'old-content'）
      // 不一致（模拟不同时间被改写），因此只有 row3 的链接
      // 被单独剔除。
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u0')],
          3: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u3')],
        },
        bodyFingerprints: ['anchor0', 'anchor1', 'anchor2', 'old-content'],
        frameFingerprints: ['anchor0', 'anchor1', 'anchor2', 'new-content'],
        frameWidth: 80,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, 0);
      expect(result.linksByBodyLine.keys, [0]);
      expect(result.linksByBodyLine[0]!.single.url, 'u0');
    });

    test('窗口部分超出正文范围时，只剔除超出范围对应行的链接', () {
      // frameRows=4, windowOffset=0, bodyLineCount=3。
      // row1..3 分别匹配正文的 'b0'/'b1'/'b2'，全部投给 k=0
      // （共 3 票，对非空行 4 满足 min(3,4)=3 因而被采用）。
      // row0 是正文中没有的唯一内容（不参与投票），在已采用的 k=0 下
      // 映射到 i=-1（超出正文范围），所以只有 row0 的链接
      // 从结果中被剔除。
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: {
          0: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'out')],
          1: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u1')],
          2: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u2')],
          3: const [HerdrHyperlinkRange(startCol: 0, endCol: 3, url: 'u3')],
        },
        bodyFingerprints: ['b0', 'b1', 'b2'],
        frameFingerprints: ['zzz-no-match', 'b0', 'b1', 'b2'],
        frameWidth: 80,
        windowOffset: 0,
      );

      expect(result, isNotNull);
      expect(result!.k, 0);
      expect(result.linksByBodyLine.keys.toSet(), {0, 1, 2});
      expect(result.linksByBodyLine[0]!.single.url, 'u1');
      expect(result.linksByBodyLine[1]!.single.url, 'u2');
      expect(result.linksByBodyLine[2]!.single.url, 'u3');
    });
  });
  group('被拒绝的窗口（truncated 为真、links 为空、rowHashes 为空）', () {
    // helper 对拒绝显示的窗口返回 links 为空、rowHashes 为空、
    // truncated: true。这类窗口不应抛异常，而是输出零条链接
    // （与 reader 的 _alignWindow 保持一致的组装方式：frameFingerprints 全为
    // null，frameLinksByRow 为空 Map）。
    test('帧侧指纹全部为 null 时不做对齐，也不产出链接', () {
      final result = resolveHerdrHyperlinkAlignedLinks(
        frameLinksByRow: const {},
        bodyFingerprints: ['b0', 'b1', 'b2'],
        frameFingerprints: List<String?>.filled(24, null),
        frameWidth: 80,
        windowOffset: 0,
      );

      expect(result == null || result.linksByBodyLine.isEmpty, isTrue);
    });
  });
}
