/// OSC 8 链接点击的 widget 测试共用测试台（Issue #61，Phase 5 #16a/#16b）。
///
/// 通过 [pumpAnsiLinkTerminal] 一次性接好「点击 → recognizer/probe → onLinkTap →
/// shell 协调器 → 模态框/外部启动」链路，并用 url_launcher MethodChannel mock 观察启动调用
/// （参照 markdown_preview_link_guard_test.dart 的做法）。
///
/// 操作系统侧限制（AndroidManifest queries、是否安装浏览器）不在验证范围
/// （MethodChannel mock 无法复现，需真机补充验证）。
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/terminal_display_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_view_shell.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

import '../../../helpers/fake_settings_notifier.dart';

const MethodChannel urlLauncherChannel = MethodChannel(
  'plugins.flutter.io/url_launcher',
);

class _FixedTerminalDisplayNotifier extends TerminalDisplayNotifier {
  @override
  TerminalDisplayState build() => const TerminalDisplayState(
    paneWidth: 80,
    paneHeight: 24,
    screenWidth: 400.0,
    screenHeight: 800.0,
    calculatedFontSize: 14.0,
  );
}

/// 测试台的观测点（spy）。
class AnsiLinkTapHarness {
  /// url_launcher MethodChannel 调用记录（canLaunch / launch）。
  final List<MethodCall> launcherCalls = <MethodCall>[];

  /// AnsiTextView.onLinkTap 收到的 URL。
  final List<String> tappedUrls = <String>[];

  /// scrollSend 拖动发送的 tick 数。
  final List<int> ticks = <int>[];

  /// 长按后滑动的方向记录。
  final List<String> arrowSwipes = <String>[];

  /// 终端区域点击次数（外层 GestureDetector，仅 normal 模式）。
  int terminalTaps = 0;

  Iterable<MethodCall> get launches =>
      launcherCalls.where((call) => call.method == 'launch');

  Iterable<MethodCall> get canLaunches =>
      launcherCalls.where((call) => call.method == 'canLaunch');
}

/// 构建链接点击测试用的终端组件。
///
/// onLinkTap 接真实协调器（`TerminalViewShell.openExternalLink`），
/// 因此可沿真实路径验证「点击 → 模态框 → 外部启动」。也可用于取消后的重新 pump。
Widget buildAnsiLinkSubject(
  AnsiLinkTapHarness harness, {
  required String text,
  TerminalMode mode = TerminalMode.normal,
  bool openDirectly = false,
  int cursorX = 0,
  int cursorY = 0,
  double fontSize = 14.0,
  PaneHyperlinks? herdrHyperlinks,
  ScrollbackLinkCache? scrollbackLinkCache,
  ({Object? identity, int generation})? currentScrollbackSnapshotIdentity,
}) {
  return ProviderScope(
    overrides: [
      settingsProvider.overrideWith(
        () => FakeSettingsNotifier(
          settings: AppSettings(
            keepScreenOn: false,
            adjustMode: 'manual',
            fontSize: fontSize,
            openLinksDirectly: openDirectly,
          ),
        ),
      ),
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
              text: text,
              paneWidth: 80,
              paneHeight: 24,
              mode: mode,
              cursorX: cursorX,
              cursorY: cursorY,
              herdrHyperlinks: herdrHyperlinks,
              scrollbackLinkCache: scrollbackLinkCache,
              currentScrollbackSnapshotIdentity:
                  currentScrollbackSnapshotIdentity,
              onLinkTap: (url) {
                harness.tappedUrls.add(url);
                unawaited(
                  TerminalViewShell.openExternalLink(context, ref, url),
                );
              },
              onTap: () => harness.terminalTaps++,
              onScrollSendTicks: harness.ticks.add,
              onArrowSwipe: harness.arrowSwipes.add,
            ),
          ),
        ),
      ),
    ),
  );
}

/// mock url_launcher 通道，并将调用记录到 [harness]。
void mockUrlLauncher(
  WidgetTester tester,
  AnsiLinkTapHarness harness, {
  bool canLaunch = true,
}) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    urlLauncherChannel,
    (call) async {
      harness.launcherCalls.add(call);
      return canLaunch;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      urlLauncherChannel,
      null,
    ),
  );
}

/// pump 终端并返回测试台。
Future<AnsiLinkTapHarness> pumpAnsiLinkTerminal(
  WidgetTester tester, {
  required String text,
  TerminalMode mode = TerminalMode.normal,
  bool canLaunch = true,
  bool openDirectly = false,
  int cursorX = 0,
  int cursorY = 0,
  double fontSize = 14.0,
  PaneHyperlinks? herdrHyperlinks,
  ScrollbackLinkCache? scrollbackLinkCache,
  ({Object? identity, int generation})? currentScrollbackSnapshotIdentity,
}) async {
  final harness = AnsiLinkTapHarness();
  mockUrlLauncher(tester, harness, canLaunch: canLaunch);
  await tester.pumpWidget(
    buildAnsiLinkSubject(
      harness,
      text: text,
      mode: mode,
      openDirectly: openDirectly,
      cursorX: cursorX,
      cursorY: cursorY,
      fontSize: fontSize,
      herdrHyperlinks: herdrHyperlinks,
      scrollbackLinkCache: scrollbackLinkCache,
      currentScrollbackSnapshotIdentity: currentScrollbackSnapshotIdentity,
    ),
  );
  await tester.pumpAndSettle();
  return harness;
}

/// 将根 [InlineSpan] 扁平化（返回 TextSpan 及其起始布局偏移）。
///
/// WidgetSpan（光标等）在文本布局中占用 1 个占位字符（\uFFFC），
/// 因此偏移需 +1（与 RenderParagraph 的 `getPositionForOffset` /
/// `getBoxesForRange` 基准一致）。
List<(TextSpan, int)> flattenTextSpans(InlineSpan root) {
  final result = <(TextSpan, int)>[];
  var offset = 0;
  // // WidgetSpan.visitChildren 的实现会持续把自身传给 visitor，
  //   // 不带基于 identity 的访问守卫递归遍历会陷入死循环。
  final visited = Expando<bool>();
  void visit(InlineSpan span) {
    if (visited[span] ?? false) {
      return;
    }
    visited[span] = true;
    if (span is TextSpan) {
      result.add((span, offset));
      offset += span.text?.length ?? 0;
    } else {
      offset += 1;
    }
    span.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root);
  return result;
}

/// 根据行文本（部分匹配）返回该行的 [RenderParagraph]。
RenderParagraph renderParagraphOfRow(WidgetTester tester, Finder rowFinder) {
  expect(rowFinder, findsOneWidget, reason: '行文本唯一匹配（部分匹配）');
  // // find.textContaining 匹配 RichText 自身，用 ancestor 找不到。
  //   // 从 element 的 renderObject（子树首个 RenderObject，即
  //   // Text.rich 的 RenderParagraph）解析得到。
  final renderObject = tester.element(rowFinder).renderObject;
  if (renderObject is RenderParagraph) {
    return renderObject;
  }
  RenderParagraph? found;
  void visit(RenderObject child) {
    if (found != null) {
      return;
    }
    if (child is RenderParagraph) {
      found = child;
      return;
    }
    child.visitChildren(visit);
  }

  renderObject?.visitChildren(visit);
  if (found == null) {
    fail('未找到该行的 RenderParagraph（部分匹配）');
  }
  return found!;
}

/// 返回指定字符偏移中心的局部点击坐标（二分查找）。
///
/// RenderParagraph 没有逆向换算 API，而新建原始 TextPainter 重新 layout
/// 会触发 WidgetSpan 未设置 placeholder 尺寸的断言失败，因此
/// 对真实完成布局的 [RenderParagraph.getPositionForOffset] 做二分查找，
/// 求出字符边界的 x 坐标（终端行为 maxLines: 1 的单行）。
Offset localTapPosition(RenderParagraph rp, int charOffset) {
  final midY = rp.size.height / 2;
  var lo = 0.0;
  var hi = rp.size.width;
  for (var i = 0; i < 40; i++) {
    final mid = (lo + hi) / 2;
    final position = rp.getPositionForOffset(Offset(mid, midY));
    if (position.offset < charOffset) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return Offset((lo + hi) / 2, midY);
}

/// 返回部分匹配 span 中第一个匹配项的全局点击坐标。
Offset linkSpanGlobalPosition(WidgetTester tester, String substring) {
  final rp = renderParagraphOfRow(tester, find.textContaining(substring));
  for (final (span, start) in flattenTextSpans(rp.text)) {
    final text = span.text;
    if (text != null && text.contains(substring)) {
      final localIndex = text.indexOf(substring) + substring.length ~/ 2;
      return rp.localToGlobal(localTapPosition(rp, start + localIndex));
    }
  }
  fail('未找到 span：$substring');
}

/// 点击部分匹配的 span（同时消化模态框展示等异步处理）。
Future<void> tapLinkText(WidgetTester tester, String substring) async {
  await tester.tapAt(linkSpanGlobalPosition(tester, substring));
  await tester.pumpAndSettle();
}

/// 收集树中的所有 [TapGestureRecognizer]（用于 identity 验证）。
List<TapGestureRecognizer> collectRecognizers(WidgetTester tester) {
  final recognizers = <TapGestureRecognizer>[];
  // // WidgetSpan.visitChildren 会持续把自身传给 visitor，因此需要
  //   // 基于 identity 的守卫，否则会无限递归导致 StackOverflow。
  final visited = Expando<bool>();
  void collect(InlineSpan span) {
    if (visited[span] ?? false) {
      return;
    }
    visited[span] = true;
    final recognizer = span is TextSpan ? span.recognizer : null;
    if (recognizer is TapGestureRecognizer) {
      recognizers.add(recognizer);
    }
    span.visitChildren((child) {
      collect(child);
      return true;
    });
  }

  for (final richText in tester.widgetList<RichText>(find.byType(RichText))) {
    collect(richText.text);
  }
  return recognizers;
}

/// 光标（DesignColors.primary 细条）的 Finder。
Finder get caretBarFinder => find.byWidgetPredicate(
  (widget) => widget is ColoredBox && widget.color == DesignColors.primary,
);

/// 将光标闪烁的显示相位确定性地固定到 on / off。
///
/// 闪烁周期为 500ms Timer，pumpAndSettle 刚结束时的相位不确定；
/// 若不符合预期则推进一个闪烁周期（600ms）对齐。
Future<void> ensureCaretPhase(WidgetTester tester, {required bool on}) async {
  if (tester.any(caretBarFinder) != on) {
    await tester.pump(const Duration(milliseconds: 600));
  }
  expect(tester.any(caretBarFinder), on);
}
