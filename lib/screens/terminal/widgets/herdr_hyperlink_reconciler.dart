// Herdr OSC 8 超链接（普通显示）：把 PaneHyperlinks 叠加到正文已解析的行
// 上。
//
// 把 [HerdrRowFingerprint] / [resolveHerdrHyperlinkAlignedLinks]（合成 frame 宽
// sanity 检查、对齐、按行抑制的纯函数）与
// [overlayHerdrHyperlinks] 接到 `PaneHyperlinks` 上的
// 一层。只含纯函数（无 I/O、无 backend 依赖）。
//
// 滚动模式（`TerminalMode.select`）不走这条路径
// （滚动模式中，普通显示下取得的 viewport 链接不
// 叠加）。由调用方（[AnsiTextView]）按模式切换。
library;

import '../../../services/backend/domain/pane_frame_reader.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_alignment.dart';
import '../../../services/terminal/ansi_parser.dart';
import '../session/session_models.dart' show paneHyperlinksEquals;
import 'herdr_hyperlink_overlay.dart';

/// 普通显示的链接叠加（对齐与抑制规则的合成）。
///
/// - [bodyLines]：`AnsiDisplayModel.parsedLines()` 的结果（正文已解析的行）。
/// - [parser]：生成 [bodyLines] 的 `AnsiDisplayModel.parser`。直接
///   桥接到实际的行叠加（[overlayHerdrHyperlinks]）。
/// - [hyperlinks]：helper `hyperlinks` 子命令的获取结果。为 `null`
///   （未获取、设置关闭、非 herdr backend）时原样返回 [bodyLines]。
/// - [paneWidth]：当前计算不再使用（helper 改为优先使用实际 pty 尺寸，
///   而不是 Dart 传入的值，因此 frame 宽度不再检查「与请求宽度
///   是否一致」）。因为它属于输入定义（解析结果、链接结果、paneWidth、
///   paneHeight），所以仍计入 [HerdrHyperlinkReconcileMemo] 的缓存键
///   （与 [paneHeight] 同等对待）。
///
/// 适用的抑制规则：
/// - frame 宽度：只做 helper 实际使用的 frame 宽度（[PaneHyperlinks.frameWidth]）的
///   sanity 检查（`frameWidth <= 0` 则抑制）。宽度不一致（正文与
///   frame 的实际折行不同）会表现为行指纹不一致，
///   由下面 2 条规则捕获。
/// - 对齐：无法用多数表决出正文行与 frame 行对应关系（差 k）的窗口，
///   抑制其全部链接。
/// - 行指纹：对齐后，对应的正文行与 frame 行指纹
///   不一致的行，只抑制该行的链接。
///
/// 不 throw。
List<ParsedLine> reconcileHerdrHyperlinks({
  required List<ParsedLine> bodyLines,
  required AnsiParser parser,
  required PaneHyperlinks? hyperlinks,
  required int paneWidth,
}) {
  if (hyperlinks == null || hyperlinks.links.isEmpty) return bodyLines;

  final bodyLineCount = bodyLines.length;
  final frameRows = hyperlinks.frameHeight;
  if (bodyLineCount == 0 || frameRows <= 0) return bodyLines;

  final bodyFingerprints = List<String?>.generate(
    bodyLineCount,
    (i) => HerdrRowFingerprint.rowFingerprint(
      bodyLines[i].segments.map((s) => s.text).join(),
    ),
    growable: false,
  );
  final frameFingerprints = List<String?>.generate(
    frameRows,
    (r) => hyperlinks.rowFingerprints[r],
    growable: false,
  );

  // 把 PaneHyperlinks.links（按 url 聚合）改组成对齐的输入形式
  // （frame 行号 → 该行的链接区间）。
  final frameLinksByRow = <int, List<HerdrHyperlinkRange>>{};
  for (final link in hyperlinks.links) {
    for (final range in link.ranges) {
      (frameLinksByRow[range.row] ??= <HerdrHyperlinkRange>[]).add(
        HerdrHyperlinkRange(
          startCol: range.startCol,
          endCol: range.endCol,
          url: link.url,
        ),
      );
    }
  }

  // 普通显示不会改变 Herdr 的滚动位置。窗口位置
  // offset_from_bottom 恒为 0。
  const windowOffset = 0;

  // 基于行指纹的对齐（多数表决）与 frame 宽度、按行抑制的合成
  // （委托给纯函数）。frame 宽度只做 helper 实际使用的 frameWidth 的
  // sanity 检查。
  final aligned = resolveHerdrHyperlinkAlignedLinks(
    frameLinksByRow: frameLinksByRow,
    bodyFingerprints: bodyFingerprints,
    frameFingerprints: frameFingerprints,
    frameWidth: hyperlinks.frameWidth,
    windowOffset: windowOffset,
  );
  if (aligned == null) return bodyLines; // frame 宽度 sanity 检查或对齐失败
  if (aligned.linksByBodyLine.isEmpty) return bodyLines; // 按行排除后所有行都被抑制

  return overlayHerdrHyperlinks(
    parser: parser,
    parsedLines: bodyLines,
    linksByLine: aligned.linksByBodyLine,
  );
}

/// 缓存 [reconcileHerdrHyperlinks] 最近一次调用结果
/// （输入（正文的解析结果、链接
/// 结果、paneWidth、paneHeight）相同时直接返回上次的结果）。
///
/// 预期由 [AnsiTextViewState] 持有 1 个实例，每次 `build()` 调用 [reconcile]。
/// 为把调用方限制为 1 个，只记住最近 1 次
/// （不堆积大量不同输入组合）。
///
/// 调用约定与 [reconcileHerdrHyperlinks] 相同（不 throw、同步、
/// 副作用只有更新这份缓存）。[bodyLines] 按 identity、[hyperlinks] 按
/// identity 或 [paneHyperlinksEquals] 任一匹配时，返回与上次
/// 相同的结果（同一实例）。
class HerdrHyperlinkReconcileMemo {
  List<ParsedLine>? _lastBodyLines;
  PaneHyperlinks? _lastHyperlinks;
  int? _lastPaneWidth;
  int? _lastPaneHeight;
  List<ParsedLine>? _lastResult;

  /// [reconcileHerdrHyperlinks] 的带缓存调用。
  ///
  /// [paneWidth]、[paneHeight] 不参与当前 [reconcileHerdrHyperlinks] 的计算
  /// （[paneWidth] 已从 frame 宽度判定中移除。[paneHeight]
  /// 本来就没用到），但它们属于输入定义（解析结果、链接结果、
  /// paneWidth、paneHeight），所以仍计入缓存键（防御：将来
  /// 无论哪个改成参与计算，都不会忘记
  /// 重新审视缓存键）。
  List<ParsedLine> reconcile({
    required List<ParsedLine> bodyLines,
    required AnsiParser parser,
    required PaneHyperlinks? hyperlinks,
    required int paneWidth,
    required int paneHeight,
  }) {
    final lastResult = _lastResult;
    if (lastResult != null &&
        identical(_lastBodyLines, bodyLines) &&
        _lastPaneWidth == paneWidth &&
        _lastPaneHeight == paneHeight &&
        (identical(_lastHyperlinks, hyperlinks) ||
            paneHyperlinksEquals(_lastHyperlinks, hyperlinks))) {
      return lastResult;
    }

    final result = reconcileHerdrHyperlinks(
      bodyLines: bodyLines,
      parser: parser,
      hyperlinks: hyperlinks,
      paneWidth: paneWidth,
    );

    _lastBodyLines = bodyLines;
    _lastHyperlinks = hyperlinks;
    _lastPaneWidth = paneWidth;
    _lastPaneHeight = paneHeight;
    _lastResult = result;
    return result;
  }
}
