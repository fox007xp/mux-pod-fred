// Herdr OSC 8 超链接（滚动模式）：将 ScrollbackLinkCache 叠加到正文的
// 解析行之上。
//
// 将 [overlayHerdrHyperlinks]（原样复用）对接到
// `ScrollbackLinkCache` 的胶水层。
//
// 世代守卫：仅当 `cache.identity` 与 `cache.generation`
// （ScrollbackLinkCache 用 identity 对象与 generation 共同标识快照）
// 都与 [currentSnapshotIdentity] 一致时才叠加。
// identity 使用 `==`（值相等）比较：若只比较 generation，重建控制器或重连后
// 序号可能偶然相同而发生碰撞。identity 的实际值（`HerdrTargetIdentity`）每次
// 调用都会新建一个 record 实例，因此若用 `identical` 比较，生产环境中会永远
// 不相等，导致链接一次也无法显示。
// 故与 `HerdrController.isCurrentIdentity` 保持一致的「值相等」标准。
// 若不相等（例如快照已替换，但缓存里只有旧世代结果），原样返回正文
// （与 `TerminalScrollFollowController.currentSnapshotIdentity` 注释中
// 「不将替换快照后的旧结果混入显示」的意图一致）。
// （同上）。
// （同上）。
//
// 普通显示模式（herdr_hyperlink_reconciler.dart）不使用本路径（反之，
// 滚动模式下也不会叠加普通显示模式获取的视口链接）。
// 由调用方（[AnsiTextView]）按当前模式决定走哪条路径。
library;

import '../../../services/herdr/hyperlink/scrollback_link_cache.dart';
import '../../../services/terminal/ansi_parser.dart';
import 'herdr_hyperlink_overlay.dart';

/// 滚动模式的链接叠加。
///
/// - [bodyLines]：`AnsiDisplayModel.parsedLines()` 的结果（select 模式下为
/// 进入滚动模式时固定的正文内容）。
/// - [parser]：生成 [bodyLines] 所用的 `AnsiDisplayModel.parser`。
/// - [cache]：若为 `null` 则不叠加（不在滚动模式或功能关闭时叠加）。
///   未取得等）。
/// - [currentSnapshotIdentity]：若为 `null`，或其 `identity`/`generation`
/// 与 `cache.identity`/`cache.generation` 任一项不一致，则不叠加。
///
/// 不抛异常。
List<ParsedLine> overlayScrollbackHyperlinks({
  required List<ParsedLine> bodyLines,
  required AnsiParser parser,
  required ScrollbackLinkCache? cache,
  required ({Object? identity, int generation})? currentSnapshotIdentity,
}) {
  if (cache == null) return bodyLines;
  final cacheGeneration = cache.generation;
  if (cacheGeneration == null) return bodyLines;
  if (currentSnapshotIdentity == null) return bodyLines; // 世代守卫
  if (cache.identity != currentSnapshotIdentity.identity ||
      cacheGeneration != currentSnapshotIdentity.generation) {
    // 快照已替换，或未跨 generation 的重连
    // （仅 identity 发生变化的情况）。
    return bodyLines;
  }

  final linksByLine = cache.linksByBodyLine;
  if (linksByLine.isEmpty) return bodyLines;

  return overlayHerdrHyperlinks(
    parser: parser,
    parsedLines: bodyLines,
    linksByLine: linksByLine,
  );
}

/// 缓存最近一次 [overlayScrollbackHyperlinks] 调用结果的记忆化封装
/// （相当于 `HerdrHyperlinkReconcileMemo` 的滚动模式版本）。
///
/// `(cache.identity, cache.generation, cache.revision,
/// currentSnapshotIdentity.identity, currentSnapshotIdentity.generation)`
/// 仅使用 `generation` 作为键会漏掉同一 generation 内新拉取的窗口（ScrollbackLinkCache
/// 被设计为不改变 generation 只更新内容），因此键里包含内容版本信息；同时带上 identity
/// 的原因与世代守卫相同（详见 [ScrollbackLinkCache.revision] 文档）。
/// （见上句）。
///
/// 预期由 [AnsiTextViewState] 持有一个实例，每次 `build()` 调用 [overlay]。
/// 调用约定与 [overlayScrollbackHyperlinks] 相同（不抛异常、同步执行、
/// 副作用仅限更新本记忆缓存）。
class HerdrScrollbackHyperlinkMemo {
  List<ParsedLine>? _lastBodyLines;
  Object? _lastIdentity;
  int? _lastGeneration;
  int? _lastRevision;
  Object? _lastCurrentIdentity;
  int? _lastCurrentGeneration;
  List<ParsedLine>? _lastResult;

  /// [overlayScrollbackHyperlinks] 的记忆化调用入口。
  List<ParsedLine> overlay({
    required List<ParsedLine> bodyLines,
    required AnsiParser parser,
    required ScrollbackLinkCache? cache,
    required ({Object? identity, int generation})? currentSnapshotIdentity,
  }) {
    final identity = cache?.identity;
    final generation = cache?.generation;
    final revision = cache?.revision;
    final currentIdentity = currentSnapshotIdentity?.identity;
    final currentGeneration = currentSnapshotIdentity?.generation;

    final lastResult = _lastResult;
    if (lastResult != null &&
        identical(_lastBodyLines, bodyLines) &&
        _lastIdentity == identity &&
        _lastGeneration == generation &&
        _lastRevision == revision &&
        _lastCurrentIdentity == currentIdentity &&
        _lastCurrentGeneration == currentGeneration) {
      return lastResult;
    }

    final result = overlayScrollbackHyperlinks(
      bodyLines: bodyLines,
      parser: parser,
      cache: cache,
      currentSnapshotIdentity: currentSnapshotIdentity,
    );

    _lastBodyLines = bodyLines;
    _lastIdentity = identity;
    _lastGeneration = generation;
    _lastRevision = revision;
    _lastCurrentIdentity = currentIdentity;
    _lastCurrentGeneration = currentGeneration;
    _lastResult = result;
    return result;
  }
}
