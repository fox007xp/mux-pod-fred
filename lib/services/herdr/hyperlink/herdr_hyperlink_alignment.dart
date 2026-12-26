// Herdr OSC 8 超链接：行指纹（FNV-1a）与
// 正文行和 helper 帧行之间的对齐匹配。
//
// 仅包含纯函数（无 I/O、不依赖后端）。指纹算法通过共享测试向量
// `tools/herdr-caret-helper/testdata/fingerprint_vectors.json` 验证，
// 确保与 Rust 侧 `tools/herdr-caret-helper/src/tracker.rs::row_fingerprint`
// 字节级输出完全一致。
//
// 放在 lib/services 下（不依赖 backend/展示层的纯对齐逻辑）。
// `HerdrHyperlinkRange` 也定义在此，因为它是 reader/cache（services 层）
// 和 widgets 层（overlay/reconciler）共同引用的共享类型。
// widgets 侧通过 `herdr_hyperlink_overlay.dart` re-export 此类型
//（避免形成 lib/services → lib/screens 的反向依赖）。
library;

import 'dart:convert';
import 'dart:math' as math;

/// helper 返回的单个链接范围（以显示单元格为单位，含两端；对应 helper 输出
/// `ranges` 元素 `[row, startCol, endCol]` 中去掉 row 后的部分）。
final class HerdrHyperlinkRange {
  /// 起始列（0 起，以显示单元格为单位）。
  final int startCol;

  /// 结束列（0 起，以显示单元格为单位，包含该列）。
  final int endCol;

  final String url;

  const HerdrHyperlinkRange({
    required this.startCol,
    required this.endCol,
    required this.url,
  });

  /// 值相等性（供 `ScrollbackLinkCache.applyWindowResult` 判断
  /// 「内容是否真的发生了变化」）。
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HerdrHyperlinkRange &&
          startCol == other.startCol &&
          endCol == other.endCol &&
          url == other.url);

  @override
  int get hashCode => Object.hash(startCol, endCol, url);
}

/// 64 位 FNV-1a 指纹。
///
/// 与 Rust 实现（`tracker.rs`）相同的算法：offset basis
/// `0xcbf29ce484222325`、prime `0x100000001b3`，对 UTF-8 字节序列做 FNV-1a，
/// 输出补零至 16 位的小写十六进制字符串。
class HerdrRowFingerprint {
  HerdrRowFingerprint._();

  static const int _offsetBasis = 0xcbf29ce484222325;
  static const int _prime = 0x100000001b3;

  /// 计算 64 位 FNV-1a 哈希并返回补零 16 位的小写十六进制字符串。
  ///
  /// Dart 的 `int` 在原生环境是 64 位有符号整数，乘法和 XOR 按 64 位回绕
  ///（与 Rust `u64` 的 wrapping 运算位模式一致）。格式化十六进制时通过
  /// [BigInt.toUnsigned] 确保符号位正确处理
  ///（`int.toUnsigned(64)` 在 64 位宽度下是空操作会保留负号，因此不用）。
  static String fnv1a64Hex(List<int> bytes) {
    var hash = _offsetBasis;
    for (final byte in bytes) {
      hash ^= byte;
      hash *= _prime;
    }
    return BigInt.from(hash).toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  /// 行的指纹。
  ///
  /// 约定 [displayText] 传入行的显示字符串（拼接已写入单元格的字符，
  /// 不含全角字符的后半占位单元格）。只去掉末尾的 U+0020（半角空格），
  /// 对剩余 UTF-8 字节计算 FNV-1a。去空格后为空的行返回 `null`（不产生指纹）。
  static String? rowFingerprint(String displayText) {
    var end = displayText.length;
    while (end > 0 && displayText.codeUnitAt(end - 1) == 0x20) {
      end--;
    }
    if (end == 0) return null;
    return fnv1a64Hex(utf8.encode(displayText.substring(0, end)));
  }
}

/// 多数表决选定的对齐结果。
final class HerdrHyperlinkAlignment {
  /// 读取正文时与抓取帧时的行数差（被选中的 k 值）。
  final int k;

  const HerdrHyperlinkAlignment(this.k);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HerdrHyperlinkAlignment && k == other.k);

  @override
  int get hashCode => k.hashCode;
}

/// 将帧中的第 r 行（0 起）映射到正文的第 i 行（0 起）。
///
/// d = [windowOffset] + ([frameRows] − 1 − [frameRow])。
/// i = ([bodyLineCount] − 1 − d) + [k]。
/// 超出范围（i < 0 || i >= bodyLineCount）时无对应正文行，返回 `null`。
int? alignFrameRowToBodyLine({
  required int frameRow,
  required int frameRows,
  required int windowOffset,
  required int bodyLineCount,
  required int k,
}) {
  final d = windowOffset + (frameRows - 1 - frameRow);
  final i = (bodyLineCount - 1 - d) + k;
  if (i < 0 || i >= bodyLineCount) return null;
  return i;
}

/// 通过多数表决确定正文行与帧行之间的偏移差 k。
///
/// - [bodyFingerprints]：正文各行指纹（下标 = 行号 i，0 起；空行为 `null`）。
/// - [frameFingerprints]：helper 帧各行指纹（下标 = 行号 r，0 起；空行为 `null`）。
/// - [windowOffset]：当前窗口的 `offset_from_bottom`（记作 a）。
///
/// 无法对齐时返回 `null`（抑制该窗口的全部链接）。
/// 不抛异常，纯函数无副作用。
HerdrHyperlinkAlignment? resolveHerdrHyperlinkAlignment({
  required List<String?> bodyFingerprints,
  required List<String?> frameFingerprints,
  required int windowOffset,
}) {
  final bodyLineCount = bodyFingerprints.length;
  final frameRows = frameFingerprints.length;

  // 统计在正文中的出现次数（出现 9 次及以上视为「近空行/重复行」，投票中排除）。
  // 同时只为出现不足 9 次的指纹建立「指纹 → 正文行号」索引
  //（每个键最多保留 8 项）。避免「帧行数 × 正文总行数」的暴力两两比对，
  // 让投票复杂度降为「帧非空行数 × 最多 8」的线性时间
  //（滚动模式下正文最多 20000 行，且会在 build 中调用）。
  final occurrences = <String, int>{};
  for (final fp in bodyFingerprints) {
    if (fp == null) continue;
    occurrences[fp] = (occurrences[fp] ?? 0) + 1;
  }
  final bodyIndicesByFingerprint = <String, List<int>>{};
  for (var i = 0; i < bodyLineCount; i++) {
    final fp = bodyFingerprints[i];
    if (fp == null) continue;
    if (occurrences[fp]! >= 9) continue;
    (bodyIndicesByFingerprint[fp] ??= <int>[]).add(i);
  }

  final nonEmptyFrameRows = <int>[];
  for (var row = 0; row < frameRows; row++) {
    if (frameFingerprints[row] != null) nonEmptyFrameRows.add(row);
  }
  if (nonEmptyFrameRows.isEmpty) return null;

  final votes = <int, int>{};
  for (final row in nonEmptyFrameRows) {
    final fp = frameFingerprints[row]!;
    final matches = bodyIndicesByFingerprint[fp];
    if (matches == null) continue;
    final d = windowOffset + (frameRows - 1 - row);
    for (final i in matches) {
      final k = i - (bodyLineCount - 1 - d);
      votes[k] = (votes[k] ?? 0) + 1;
    }
  }
  if (votes.isEmpty) return null;

  final sorted = votes.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final top = sorted.first;

  // 条件 (1)：得票数不少于帧非空行数的 50%，且不少于
  // min(3, 非空行数)。
  if (2 * top.value < nonEmptyFrameRows.length) return null;
  if (top.value < math.min(3, nonEmptyFrameRows.length)) return null;

  // 条件 (2)：得票数严格多于第二名（平票不采纳）。
  if (sorted.length > 1 && sorted[1].value >= top.value) return null;

  return HerdrHyperlinkAlignment(top.key);
}

/// 将多数表决对齐（确定偏移 k）与帧宽度健全性检查、逐行剔除组合起来，
/// 把帧的逐行链接范围转换为「正文行号 → 链接范围」映射
///（返回采用的 k 与通过校验的行，或返回整列失败）。
///
/// 不依赖具体来源类型（如 `PaneHyperlinks`）的纯函数，
/// 各来源的组装逻辑分离在 reconciler 中。
///
/// - [frameLinksByRow]：helper 帧行号（0 起）→ 该行链接范围列表。
/// - [frameWidth]：直接信任 helper 实际使用的帧宽
///  （helper 读取到的真实 PTY 尺寸比 Dart 端传来的值更优先，
///   因此不再以它与 Dart 端「请求宽度」是否相等作为帧正确的依据）。
///   只做损坏数据的健全性检查（`frameWidth <= 0`）。宽度不一致
///  （正文与帧实际换行不同）会表现为逐行指纹不匹配，由对齐失败或
///   逐行剔除机制捕获。
/// - [bodyFingerprints] / [frameFingerprints] / [windowOffset]：用于对齐
///  （无法确定 k 的窗口抑制所有链接）。
/// - 对齐后，对应正文行与帧行指纹不一致的行，只剔除该行的链接
///  （不放进结果 Map）。
///
/// 若帧宽健全性检查或对齐失败，返回 `null`（对齐失败）。
/// 若逐行剔除后所有行都被剔除，则返回空 Map（对齐本身已成功）。
/// 不抛异常；除复用上次计算结果外无副作用。
HerdrHyperlinkAlignedLinks? resolveHerdrHyperlinkAlignedLinks({
  required Map<int, List<HerdrHyperlinkRange>> frameLinksByRow,
  required List<String?> bodyFingerprints,
  required List<String?> frameFingerprints,
  required int frameWidth,
  required int windowOffset,
}) {
  // 帧宽只做健全性检查（不再与请求宽度比对）。
  // 只确认 helper 实际使用的 frameWidth 未损坏（为正值）。
  // frameRows 为 0 的检查由下方的 bodyLineCount/frameRows 判断负责。
  if (frameWidth <= 0) return null; // 帧宽健全性检查

  final bodyLineCount = bodyFingerprints.length;
  final frameRows = frameFingerprints.length;
  if (bodyLineCount == 0 || frameRows == 0) return null;

  final alignment = resolveHerdrHyperlinkAlignment(
    bodyFingerprints: bodyFingerprints,
    frameFingerprints: frameFingerprints,
    windowOffset: windowOffset,
  );
  if (alignment == null) return null; // 整列失敗

  final linksByBodyLine = <int, List<HerdrHyperlinkRange>>{};
  for (final entry in frameLinksByRow.entries) {
    final frameRow = entry.key;
    if (frameRow < 0 || frameRow >= frameRows) continue;
    final bodyIndex = alignFrameRowToBodyLine(
      frameRow: frameRow,
      frameRows: frameRows,
      windowOffset: windowOffset,
      bodyLineCount: bodyLineCount,
      k: alignment.k,
    );
    if (bodyIndex == null) continue;

    // 对齐后，若对应行的指纹不一致，
    // 只抑制该行的链接。
    final frameFp = frameFingerprints[frameRow];
    final bodyFp = bodyFingerprints[bodyIndex];
    if (frameFp == null || bodyFp == null || frameFp != bodyFp) continue;

    (linksByBodyLine[bodyIndex] ??= <HerdrHyperlinkRange>[]).addAll(
      entry.value,
    );
  }

  return HerdrHyperlinkAlignedLinks(
    k: alignment.k,
    linksByBodyLine: linksByBodyLine,
  );
}

/// [resolveHerdrHyperlinkAlignedLinks] 的返回结果（对齐成功时）。
final class HerdrHyperlinkAlignedLinks {
  /// 最终采用的偏移量 k。
  final int k;

  /// 通过帧宽检查、对齐与逐行剔除后的「正文行号 → 链接范围」映射。
  final Map<int, List<HerdrHyperlinkRange>> linksByBodyLine;

  const HerdrHyperlinkAlignedLinks({
    required this.k,
    required this.linksByBodyLine,
  });
}
