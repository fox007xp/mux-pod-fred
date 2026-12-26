import 'package:flutter/foundation.dart' show visibleForTesting;

import 'ansi_models.dart';
import 'ansi_sgr_parser.dart';

/// 一条按字符偏移（UTF-16 code unit）表示的 URL 范围
/// （作为 [AnsiLineParser.overlayLineLinks] 的输入）。
///
/// 为使记忆化键比较按值相等判断，覆写 `==` / `hashCode`
/// （与本文件的 [AnsiStyle] 同一做法。不采用自由函数而写在这里：
/// 因为它是仅在本文件内部使用的小型值类型）。
final class CharLinkRange {
  /// 起始（inclusive）。
  final int start;

  /// 结束（exclusive）。
  final int end;

  final String url;

  const CharLinkRange({
    required this.start,
    required this.end,
    required this.url,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CharLinkRange &&
          start == other.start &&
          end == other.end &&
          url == other.url;

  @override
  int get hashCode => Object.hash(start, end, url);
}

/// [AnsiLineParser] 按原始行保存的最近一次链接叠加结果。
class _OverlayMemo {
  final List<CharLinkRange> ranges;
  final ParsedLine line;
  const _OverlayMemo(this.ranges, this.line);
}

/// 将 ANSI 文本拆分为片段（Segment）列表与行列表。
///
/// SGR 参数解析委托给注入的 [AnsiSgrParser]。
/// 持有行解析缓存（[_lineCache]）。
///
/// 路径分离（设计 v2）：[parse] 不做归一化、不切分换行，直接扫描整个输入；
/// [parseLines] 执行 CRLF/CR 归一化 + 按行切分 + 行缓存查找。
/// 两者的核心扫描循环体共用 [_scan]，预处理逻辑各自独立。
class AnsiLineParser {
  /// 转义序列匹配模式：用一条正则同时消费 SGR（ESC[...m）与 OSC（ESC]...BEL|ST），
  /// 保持单遍 allMatches 循环，位置顺序交由正则引擎保证（设计 D1/D2）。
  /// （接上句）。
  ///
  /// 第三个分支匹配未终止的 OSC（行内未出现 BEL/ST 时）并消费到行尾。
  /// 支持的终止符只有 7-bit ST（`ESC\`）与 BEL（`0x07`），
  /// 不支持 8-bit ST（`0x9C`）。
  static final _escapeRegex = RegExp(
    r'\x1b\[([0-9;]*)m'
    r'|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)'
    r'|\x1b\][^\x07\x1b]*',
  );

  /// OSC 8 头部匹配：形如 `ESC]8;params;URI...`。忽略 params（如 id= 提示参数）；
  /// URI 不包含终止符（BEL/ST）。为正确处理 URI 内的 `;`，第二个 `;` 之后的部分
  /// 采用贪婪匹配。
  static final _osc8Regex = RegExp(r'^\x1b\]8;[^;\x07\x1b]*;([^\x07\x1b]*)');

  /// SGR 参数解析器
  final AnsiSgrParser _sgr;

  AnsiLineParser({required AnsiSgrParser sgr}) : _sgr = sgr;

  /// 增量解析缓存：
  /// （开始样式, 开始 URL 状态, 行文本）→ 已解析行。
  /// 由于行的输出只取决于（开始样式, 开始 URL 状态, 文本）（🤝#2 跨行 URL carry），
  /// 即使位置变化（输出滚动导致所有行整体上移），相同键也能复用，
  /// 重新解析只发生在末尾新增的行上。同时因为返回同一个 ParsedLine 实例，
  /// SpanRenderer 的 span 缓存（弱引用键）也会一并命中。
  /// （接上句）。
  Map<(AnsiStyle, String?, String), ParsedLine> _lineCache = const {};

  /// [overlayLineLinks] 生成的链接叠加行的记忆缓存。
  ///
  /// 键为原始行实例（[parseLines] 返回的实例），每个原始行只保留最近 1 条结果
  /// （弱引用键：原始行被 GC 回收时此条目一并消失。不经过 `_lineCache` 的直接缓存仅此一处）。
  /// （接上句）。
  final Expando<_OverlayMemo> _overlays = Expando<_OverlayMemo>(
    'herdrOverlayMemo',
  );

  /// 将 ANSI 文本拆分为片段（Segment）
  ///
  /// 不做换行归一化（CRLF/CR 替换）与切行，将输入作为单一数据流整体扫描（与 [parseLines] 路径分离）；
  /// CR 作为普通文本保留在结果中。
  List<AnsiSegment> parse(String input) {
    return _scan(input, AnsiStyle.defaultStyle, null).segments;
  }

  /// 按行解析（用于虚拟列表滚动渲染）
  ///
  /// 逐行独立解析，并将样式与 OSC 8 链接状态（endUrl）传递到下一行
  /// （🤝#2 跨行 URL carry）。
  /// 返回的 [ParsedLine] 列表供虚拟列表按行渲染使用。
  List<ParsedLine> parseLines(String input) {
    // 因 PTY 输出常混入 \r\n 或行末 \r，在切分换行前先做归一化
    // （由 \n\n 产生的空行不在此删除，作为真实数据中的空行保留）。
    final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '');
    final lines = normalized.split('\n');
    final prev = _lineCache;
    final next = <(AnsiStyle, String?, String), ParsedLine>{};
    final parsed = <ParsedLine>[];
    var currentStyle = AnsiStyle.defaultStyle;
    String? currentUrl;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final key = (currentStyle, currentUrl, line);
      // 只要（开始样式, 开始 URL 状态, 文本）一致，无论处于哪一行都可复用
      // 缓存结果（避免重新解析）。
      var pl = next[key] ?? prev[key];
      if (pl == null) {
        final r = _scan(line, currentStyle, currentUrl);
        pl = ParsedLine(
          segments: r.segments,
          endStyle: r.endStyle,
          endUrl: r.endUrl,
        );
      }
      parsed.add(pl);
      next[key] = pl;
      currentStyle = pl.endStyle;
      currentUrl = pl.endUrl;
    }

    _lineCache = next;
    return parsed;
  }

  /// 判断给定实例是否与最近一次 [parseLines] 返回的 [ParsedLine]
  /// 或该行最近一次 [overlayLineLinks] 的结果 [identical]。
  /// 这不改变原有含义，只是把「是否为最近 parseLines 返回的行」的判断范围
  /// 扩展到由该行生成的最近一次叠加结果。若原始行从 `_lineCache` 中移除，
  /// 对应的叠加结果也随之退出判定范围（因 [_overlays] 是以原始行为键的弱引用表）。
  /// （接上句）。
  ///
  /// span 缓存（SpanRenderer 的弱引用 Expando）依赖 ParsedLine 实例的同一性，
  /// 因此在外观委托入口处用 assert 校验「必须是 LineParser 生成的实例」的
  /// 检测入口（用于捕获设计 v2 中的违约调用）。
  /// （接上句）。
  bool contains(ParsedLine line) => _lineCache.values.any(
    (p) => identical(p, line) || identical(_overlays[p]?.line, line),
  );

  /// 返回将字符偏移 URL 范围叠加到 [line]（必须是 [parseLines] 返回的原始行实例，
  /// 不能传 [overlayLineLinks] 的历史返回值）后的新行。
  ///
  /// 调用约定：
  /// - 空值：[line]、[ranges] 与返回值均不可为空。[ranges] 允许为空列表
  /// （此时原样返回 [line]，不创建新实例）。
  /// （接上句）。
  /// - 失败处理：不抛异常。每个区间按 [line] 的总字符长度做 clamp 截断，
  /// 截断后满足 `start >= end` 的区间丢弃。区间重叠时，
  /// 优先采用 [ranges] 中排在前面的项（确定性规则）。
  /// - 同步处理。
  /// - 副作用仅限于更新每个 [line] 只保留最近 1 条结果的记忆表（[_overlays]），
  /// 不修改 [_lineCache]（[parseLines] 的行缓存）。
  ///
  /// 若 [line] 不在最近一次 [parseLines] 的行缓存中，assert 会将其判定为调用方违约
  /// （[contains] 采用的是「原始行或该行最近一次叠加结果」都视为已知的宽泛判断，
  /// 不适合用作本方法的入参校验）。若把 [overlayLineLinks] 的返回值再次作为输入传入，
  /// 第二层叠加结果会以「原始行以外的键」注册进 [_overlays]，从而漏过 [contains] 的
  /// 单层判断，破坏 [AnsiParser.lineToTextSpan] 的 assert，因此这里只接受原始行实例。
  /// （接上句）。
  /// （接上句）。
  /// （接上句）。
  ParsedLine overlayLineLinks(
    ParsedLine line, {
    required List<CharLinkRange> ranges,
  }) {
    assert(
      _lineCache.values.any((p) => identical(p, line)),
      'overlayLineLinks 的 line 必须是 AnsiLineParser.parseLines 返回的'
      '实例本身，不能将 overlayLineLinks 的输出再次作为输入传入'
      '（会导致重复叠加）。',
    );
    if (ranges.isEmpty) return line;

    final memo = _overlays[line];
    if (memo != null && _sameRanges(memo.ranges, ranges)) {
      return memo.line;
    }

    final overlaid = _overlayLine(line, ranges);
    _overlays[line] = _OverlayMemo(List.unmodifiable(ranges), overlaid);
    return overlaid;
  }

  static bool _sameRanges(List<CharLinkRange> a, List<CharLinkRange> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// 在 [line] 全文本范围内叠加 [ranges]，构建新行实例
  /// （按边界切分并合并相邻且 style、url 完全相同的片段）。
  ///
  /// 前提：[ranges] 已按字符偏移给出（调用方已完成列号到字符偏移的换算）。
  /// 已有 url 的位置不被覆盖（主要判断在调用方，这里再做一层防御性检查）。
  /// 若内容无任何变化则原样返回 [line]（保持实例 identity）。
  /// （接上句）。
  ParsedLine _overlayLine(ParsedLine line, List<CharLinkRange> ranges) {
    final lineText = line.segments.map((s) => s.text).join();
    final lineLength = lineText.length;
    if (lineLength == 0) return line;

    final segmentBounds = <int>[0];
    var acc = 0;
    for (final segment in line.segments) {
      acc += segment.text.length;
      segmentBounds.add(acc);
    }

    // 各字符位置分配到的 url。先完成 clamp 和空区间剔除，再按「先出现者优先」的
    // 确定性规则填充（后续区间不覆盖已填充的位置）。
    // （接上句）。
    final assignedUrl = List<String?>.filled(lineLength, null);
    for (final range in ranges) {
      final start = range.start.clamp(0, lineLength);
      final end = range.end.clamp(0, lineLength);
      if (start >= end) continue;
      for (var pos = start; pos < end; pos++) {
        assignedUrl[pos] ??= range.url;
      }
    }

    int segmentIndexAt(int pos) {
      for (var i = 0; i < line.segments.length; i++) {
        if (pos >= segmentBounds[i] && pos < segmentBounds[i + 1]) return i;
      }
      return line.segments.length - 1;
    }

    // 收集片段边界与区间边界作为分割点，重新拼装文本内容。
    final boundarySet = <int>{0, lineLength, ...segmentBounds};
    for (final range in ranges) {
      boundarySet.add(range.start.clamp(0, lineLength));
      boundarySet.add(range.end.clamp(0, lineLength));
    }
    final boundaries = boundarySet.toList()..sort();

    final newSegments = <AnsiSegment>[];
    var changed = false;
    for (var b = 0; b < boundaries.length - 1; b++) {
      final start = boundaries[b];
      final end = boundaries[b + 1];
      if (start >= end) continue;

      final originalSegment = line.segments[segmentIndexAt(start)];
      // 若该位置已有 url 则优先保留，不做覆盖（防御性检查）。
      final url = originalSegment.url ?? assignedUrl[start];
      if (originalSegment.url == null && url != null) changed = true;

      final text = lineText.substring(start, end);
      if (newSegments.isNotEmpty) {
        final last = newSegments.last;
        if (last.style == originalSegment.style && last.url == url) {
          newSegments[newSegments.length - 1] = AnsiSegment(
            last.text + text,
            originalSegment.style,
            url: url,
          );
          continue;
        }
      }
      newSegments.add(AnsiSegment(text, originalSegment.style, url: url));
    }

    if (!changed) return line;
    return ParsedLine(
      segments: newSegments,
      endStyle: line.endStyle,
      endUrl: line.endUrl,
    );
  }

  /// 扫描文本并返回片段列表、结束样式与结束 URL 状态。
  ///
  /// [parse] 与 [parseLines] 按行扫描共用的底层扫描循环体。
  /// 预处理（归一化、切行、缓存查找、开始样式、开始 URL 状态）由各自调用路径固定处理，
  /// 不包含在本辅助函数内（保持路径分离）。
  ///
  /// OSC 字节绝不混入 [AnsiSegment.text]（消费即彻底从输出片段中剔除）。严禁采用
  /// 「文本保留、仅设隐藏标志不绘制」的中间方案，因为它会破坏光标位置与宽度计算。
  /// （接上句）。
  ({List<AnsiSegment> segments, AnsiStyle endStyle, String? endUrl}) _scan(
    String text,
    AnsiStyle startStyle,
    String? startUrl,
  ) {
    final segments = <AnsiSegment>[];
    var currentStyle = startStyle;
    var currentUrl = startUrl;
    var lastEnd = 0;

    for (final match in _escapeRegex.allMatches(text)) {
      // 追加匹配点之前的文本
      if (match.start > lastEnd) {
        final t = text.substring(lastEnd, match.start);
        if (t.isNotEmpty) {
          segments.add(AnsiSegment(t, currentStyle, url: currentUrl));
        }
      }

      // 解析 SGR 参数并更新当前样式
      final sgrParams = match.group(1);
      if (sgrParams != null) {
        currentStyle = _sgr.apply(sgrParams, currentStyle);
      } else {
        // OSC：若判定为 OSC 8 则提取 URL 并更新链接状态。
        // - 空 URI（`ESC]8;;`）→ 结束链接（null）
        // - 因 params 未闭合等无法提取 URL（无法解析的开始指令）→
        // 出于安全考虑重置链接状态（等同于空 URI 关闭链接）
        // - 未终止（行尾无 BEL/ST）但成功提取到 URL 时，进入跨行 carry（endUrl，🤝#2）。
        // 进入跨行链接传递（endUrl，🤝#2）。
        // 非 OSC 8 的其它 OSC（如窗口标题）只消费字节，不改变链接状态。
        final osc = match.group(0)!;
        if (_isOsc8(osc)) {
          currentUrl = extractOsc8Url(osc);
        }
      }
      lastEnd = match.end;
    }

    // 追加剩余未匹配的文本
    if (lastEnd < text.length) {
      final t = text.substring(lastEnd);
      if (t.isNotEmpty) {
        segments.add(AnsiSegment(t, currentStyle, url: currentUrl));
      }
    }

    return (segments: segments, endStyle: currentStyle, endUrl: currentUrl);
  }

  /// 判断 [osc] 是否为 OSC 8 超链接的开始/结束指令
  /// （以 `ESC]8;` 开头，或为未终止的仅 `ESC]8` 序列）。
  /// 不包括 `ESC]87;...` 等其它编号的 OSC。
  static bool _isOsc8(String osc) =>
      osc.startsWith('\x1b]8;') || osc == '\x1b]8';

  /// 从 OSC 8 字节序列中提取 URL 的 static 纯函数。
  ///
  /// - 非 OSC 8 或因 params 未闭合等无法解析 → 返回 null（调用方视为重置链接状态，
  /// 即无法解析的开始指令按空 URI 关闭链接处理）
  /// - 空 URI（`ESC]8;;` = 链接结束指令）→ 返回 null
  /// - URI 部分：从第二个 `;` 之后到终止符（BEL/ST）之前的全部字符
  ///
  /// 独立为纯函数后，未来若要把链接来源替换为 herdr wire 的结构化链接字段
  /// （CellData.hyperlink），只需改动这一个接入点。
  @visibleForTesting
  static String? extractOsc8Url(String osc) {
    final m = _osc8Regex.firstMatch(osc);
    final uri = m?.group(1) ?? '';
    return uri.isEmpty ? null : uri;
  }
}
