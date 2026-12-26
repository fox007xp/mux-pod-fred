/// [AnsiTextViewState.bodyLineTexts] / [TerminalViewportPort.bodyLineTexts]
/// （herdr OSC 8 超链接、滚动模式下读取链接时使用的
/// `bodyLinesFor` 的实体）的 widget 测试。
///
/// 与「行的显示字符串」（拼接有内容的单元格里的字符，不含全角字符的后半
/// 单元格）定义一致，使用与 `herdr_hyperlink_reconciler.dart` 里
/// `bodyLines[i].segments.map((s) => s.text).join()` 相同的表达式。
/// [TerminalViewportPort] 是通过 `GlobalKey<AnsiTextViewState>` 实现的中立
/// seam，所以与 `terminal_scroll_follow_controller_test.dart` 结构相同，
/// pump 真实的 `AnsiTextView` 来验证。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_viewport_port.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_alignment.dart'
    show HerdrHyperlinkRange;
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';

import '../../../helpers/fake_settings_notifier.dart';
import '../helpers/ansi_link_tap_harness.dart' show tapLinkText;

class _FixedTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 400.0,
    calculatedFontSize: 14.0,
  );
}

/// 用 [text] pump `AnsiTextView`，并返回真实的 `GlobalKey<AnsiTextViewState>`
/// （`bodyLineTexts()` 只有在已 build 的状态下才有意义）。
///
/// [scrollbackLinkCache]/[currentScrollbackSnapshotIdentity]/[onLinkTap]
/// 用于确认 overlay 确实启用了链接的测试（省略时
/// 为普通显示、无链接）。
Future<GlobalKey<AnsiTextViewState>> _pumpAnsiTextView(
  WidgetTester tester, {
  required String text,
  TerminalMode mode = TerminalMode.normal,
  ScrollbackLinkCache? scrollbackLinkCache,
  ({Object? identity, int generation})? currentScrollbackSnapshotIdentity,
  void Function(String url)? onLinkTap,
}) async {
  final key = GlobalKey<AnsiTextViewState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsProvider.overrideWith(() => FakeSettingsNotifier()),
        terminalDisplayProvider.overrideWith(
          () => _FixedTerminalDisplayNotifier(),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SizedBox(
            height: 400.0,
            child: Consumer(
              builder: (context, ref, _) => AnsiTextView(
                key: key,
                text: text,
                paneWidth: 80,
                paneHeight: 24,
                mode: mode,
                scrollbackLinkCache: scrollbackLinkCache,
                currentScrollbackSnapshotIdentity:
                    currentScrollbackSnapshotIdentity,
                onLinkTap: onLinkTap,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('全角字符的行按原样拼接（不混入后半单元格的空字符）', (tester) async {
    final key = await _pumpAnsiTextView(tester, text: '你好啊\n中文测试啊');

    final lines = key.currentState!.bodyLineTexts();

    expect(lines, hasLength(2));
    expect(lines[0], '你好啊');
    expect(lines[1], '中文测试啊');
  });

  testWidgets('含 ANSI 转义（颜色）的行会变成纯文本', (tester) async {
    final key = await _pumpAnsiTextView(
      tester,
      text: '\x1B[31mred\x1B[0m text',
    );

    final lines = key.currentState!.bodyLineTexts();

    expect(lines, hasLength(1));
    expect(lines[0], 'red text');
    expect(lines[0], isNot(contains('\x1B')));
  });

  testWidgets('返回的行数与显示正文的行数一致（应用 overlay 之前的行）', (tester) async {
    final key = await _pumpAnsiTextView(tester, text: 'alpha\nbravo\ncharlie');

    final lines = key.currentState!.bodyLineTexts();

    expect(lines, ['alpha', 'bravo', 'charlie']);
    expect(lines, hasLength('alpha\nbravo\ncharlie'.split('\n').length));
  });

  testWidgets('即使输入会让 overlay 真正启用链接，bodyLineTexts 仍是'
      '不含 URL 等装饰的纯文本（'
      'overlay 不改变正文文本本身，只比较正文文本无法区分'
      'overlay 应用前/后。这里用 tap 证明，overlay '
      '真正启用后 bodyLineTexts 的值依然不变）', (tester) async {
    final identity = Object();
    final cache = ScrollbackLinkCache()
      ..resetIfNeeded(identity: identity, generation: 1)
      ..applyWindowResult(
        generation: 1,
        offsetFromBottom: 0,
        linksByBodyLine: {
          0: const [
            HerdrHyperlinkRange(
              startCol: 6,
              endCol: 9,
              url: 'https://example.com/',
            ),
          ],
        },
      );
    final tappedUrls = <String>[];

    final key = await _pumpAnsiTextView(
      tester,
      text: 'click here now',
      mode: TerminalMode.select,
      scrollbackLinkCache: cache,
      currentScrollbackSnapshotIdentity: (identity: identity, generation: 1),
      onLinkTap: tappedUrls.add,
    );

    // overlay 确实启用了链接（显示已变化的证据。
    // 没有这一步，测试就会变成 overlay 路径根本没走动的空转测试
    // ）。
    await tapLinkText(tester, 'here');
    expect(tappedUrls, ['https://example.com/']);

    // bodyLineTexts 保持不含 URL、装饰的纯文本（
    // overlay 只是拆分 segment，正文文本本身
    // 不变，所以仅凭这个相等无法判别 overlay 应用前/后。
    // 与上面的 tap 验证合起来证明「即使 overlay 已启用，
    // bodyLineTexts 的值也不变」）。
    final lines = key.currentState!.bodyLineTexts();
    expect(lines, ['click here now']);
  });

  testWidgets(
    'TerminalViewportPort.bodyLineTexts 委托给 AnsiTextViewState.bodyLineTexts',
    (tester) async {
      final key = await _pumpAnsiTextView(tester, text: 'alpha\nbravo');
      final port = TerminalViewportPort(key);

      expect(port.bodyLineTexts(), ['alpha', 'bravo']);
    },
  );

  test('TerminalViewportPort.bodyLineTexts 在 AnsiTextView 组装之前为 null'
      '（与 visibleLineRange 相同的允许 null 约定）', () {
    final key = GlobalKey<AnsiTextViewState>();
    final port = TerminalViewportPort(key);

    expect(port.bodyLineTexts(), isNull);
  });
}
