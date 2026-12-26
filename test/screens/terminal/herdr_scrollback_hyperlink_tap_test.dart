import 'package:flutter/material.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ansi_link_tap_harness.dart';

/// herdr OSC 8 超链接（滚动模式）的 widget 测试。
///
/// [overlayScrollbackHyperlinks] / [HerdrScrollbackHyperlinkMemo] 本身的
/// 单元测试已在 herdr_scrollback_hyperlink_overlay_test.dart 中验证
/// （快照比对守卫、记忆化契约）。这里验证以下 3 点，
/// 通过直接向 `AnsiTextView` 传入 `scrollbackLinkCache`/`currentScrollbackSnapshotIdentity`
/// 的 widget 测试进行:
/// - 点击后确认对话框中出现来自 cache 的 URL
/// - 退出滚动模式后（mode != select）不再叠加
/// - 替换快照后（cache 尚未跟上）不再叠加
///
/// 选择模式的链接点击走探测路径（#15、`AnsiLinkProbeRegistry`）
/// 解决（与 `ansi_link_tap_modes_test.dart` 的“选择模式”组
/// 同一条路径。不区分是否来自解析器）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bodyText = 'click here for more';

  ScrollbackLinkCache cacheWithLink({
    required Object identity,
    required int generation,
    String url = 'https://example.com/scrollback',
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

  testWidgets('滚动模式: 点击 cache 中的链接 → 确认弹窗显示 URL → 打开 → 外部启动'
      '（分别创建的同值 identity 也能叠加）', (tester) async {
    // 生产代码的 HerdrController.captureIdentity()（herdr_controller.dart）
    // 每次调用都会创建新的 record 实例（即使内容相同
    // identical 也为 false）。确认在构建 cache 时与
    // currentScrollbackSnapshotIdentity 时分别创建的同值 identity
    // 也能完成叠加。
    final sharedCacheRef = Object();
    ({Object cache, int epoch}) captureIdentity() =>
        (cache: sharedCacheRef, epoch: 1);

    final cacheIdentity = captureIdentity();
    final currentIdentity = captureIdentity();
    expect(identical(cacheIdentity, currentIdentity), isFalse);
    expect(cacheIdentity == currentIdentity, isTrue);

    final cache = cacheWithLink(identity: cacheIdentity, generation: 1);

    final harness = await pumpAnsiLinkTerminal(
      tester,
      text: bodyText,
      mode: TerminalMode.select,
      scrollbackLinkCache: cache,
      currentScrollbackSnapshotIdentity: (
        identity: currentIdentity,
        generation: 1,
      ),
    );

    await tapLinkText(tester, 'here');
    await tester.pumpAndSettle();

    expect(find.text('Open Link?'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(harness.launches, hasLength(1));
    expect(
      (harness.launches.single.arguments as Map)['url'],
      'https://example.com/scrollback',
    );
  });

  testWidgets('退出滚动模式后（mode=normal）不再叠加 scrollbackLinkCache', (tester) async {
    final idA = Object();
    // 模拟滚动模式中已取得的缓存在退出模式后
    // （销毁完成之前）仍然残留的情况。
    final cache = cacheWithLink(identity: idA, generation: 1);

    final harness = await pumpAnsiLinkTerminal(
      tester,
      text: bodyText,
      mode: TerminalMode.normal,
      scrollbackLinkCache: cache,
      currentScrollbackSnapshotIdentity: (identity: idA, generation: 1),
    );

    // 普通模式下点击链接以外的文本会触发外层 onTap
    // （与 ansi_link_tap_modes_test.dart 相同的既有行为）。
    await tester.tap(find.textContaining(bodyText));
    await tester.pumpAndSettle();

    expect(find.text('Open Link?'), findsNothing);
    expect(harness.launches, isEmpty);
    expect(harness.tappedUrls, isEmpty);
    expect(harness.terminalTaps, 1);
  });

  testWidgets('替换快照后（cache 尚未跟上）不再叠加', (tester) async {
    final idA = Object();
    final idB = Object();
    final cache = cacheWithLink(identity: idA, generation: 1);
    final harness = AnsiLinkTapHarness();
    mockUrlLauncher(tester, harness);

    Widget subject(({Object? identity, int generation})? currentIdentity) =>
        buildAnsiLinkSubject(
          harness,
          text: bodyText,
          mode: TerminalMode.select,
          scrollbackLinkCache: cache,
          currentScrollbackSnapshotIdentity: currentIdentity,
        );

    await tester.pumpWidget(subject((identity: idA, generation: 1)));
    await tester.pumpAndSettle();

    // 确认替换前已叠加（点击会弹出弹窗）。
    await tapLinkText(tester, 'here');
    await tester.pumpAndSettle();
    expect(find.text('Open Link?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // 快照已被替换（前进到新的 identity/generation），
    // 但 cache 还只有旧世代的结果
    // （HerdrScrollbackLinkReader 尚未跟上）。
    await tester.pumpWidget(subject((identity: idB, generation: 2)));
    await tester.pumpAndSettle();

    // 已不再叠加，因此点击同一位置也不会弹出弹窗。
    await tester.tap(find.textContaining(bodyText));
    await tester.pumpAndSettle();
    expect(find.text('Open Link?'), findsNothing);
    expect(harness.launches, isEmpty);
  });
}
