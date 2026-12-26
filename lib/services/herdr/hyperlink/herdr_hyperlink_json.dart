/// 整理 `hyperlinks` 与 `scrollback-links`（单窗口）共有的输出字段
/// （`frameWidth`/`frameHeight`/`truncated`/`links`/`rowHashes`），通过手写校验
/// 将其转换为 domain 类型 [PaneHyperlinks] 的公共逻辑
/// （`links` 格式与字段排布方式与 `hyperlinks` 一致）。
///
/// 供 [HerdrHyperlinkHelperManager] 和
/// [HerdrScrollbackLinkHelperManager] 共同调用。由调用方负责
/// 把结果 decode 为 JSON 对象，以及校验本函数范围之外的字段
/// （`paneId`/`protocolVersion`/`requestedOffset`/`actualOffset`/`restore`
/// （如协议版本等）。
///
/// 校验失败抛出 [FormatException]（不做数值截断 clamp，由调用方
/// manager 捕获并包装为 [HerdrCaretHelperException]）。
/// 异常消息只包含字段名，绝不包含 URL 或 stdout 正文。
library;

import '../../backend/domain/pane_frame_reader.dart';

/// u16 上限值（row / col / frameWidth / frameHeight 共用）。
const int kHerdrHyperlinkU16Max = 0xFFFF;

/// 行指纹格式（16 位前导零补齐的小写 hex）。
final RegExp _fingerprintPattern = RegExp(r'^[0-9a-f]{16}$');

/// 从 [map] 中解析并校验 `frameWidth`/`frameHeight`/`truncated`/`links`/`rowHashes`
/// 后完成转换。
PaneHyperlinks parseHyperlinkFields(Map<String, dynamic> map) {
  final frameWidth = requiredU16(map, 'frameWidth');
  final frameHeight = requiredU16(map, 'frameHeight');
  final truncated = requiredBool(map, 'truncated');

  final linksRaw = map['links'];
  if (linksRaw is! List) {
    throw const FormatException('links must be an array');
  }
  final links = List<PaneHyperlink>.unmodifiable(
    linksRaw.map((entry) => _parseLink(entry, frameWidth, frameHeight)),
  );

  final rowHashesRaw = map['rowHashes'];
  if (rowHashesRaw is! List) {
    throw const FormatException('rowHashes must be an array');
  }
  final rowFingerprintsMutable = <int, String>{};
  for (final entry in rowHashesRaw) {
    final (row, hex) = _parseRowHash(entry, frameHeight);
    if (rowFingerprintsMutable.containsKey(row)) {
      // 直接转成 Map 会让重复键被静默覆盖，因此先检查并拒绝重复键。
      throw const FormatException('rowHashes contains a duplicate row');
    }
    rowFingerprintsMutable[row] = hex;
  }
  final rowFingerprints = Map<int, String>.unmodifiable(rowFingerprintsMutable);

  return PaneHyperlinks(
    frameWidth: frameWidth,
    frameHeight: frameHeight,
    links: links,
    rowFingerprints: rowFingerprints,
    truncated: truncated,
  );
}

PaneHyperlink _parseLink(Object? entry, int frameWidth, int frameHeight) {
  if (entry is! Map<String, dynamic>) {
    throw const FormatException('links entry must be an object');
  }
  final url = entry['url'];
  if (url is! String || url.isEmpty) {
    throw const FormatException('links[].url must be a non-empty string');
  }
  if (_containsControlChar(url)) {
    // 虽然清洗是 helper 的职责，应用侧也按 fail-closed 原则防御
    // 处理。这里不限制 URL scheme 白名单
    // （scheme 判断交给 openExternalLink，这里只检查控制字符）。
    throw const FormatException(
      'links[].url must not contain control characters',
    );
  }
  final rangesRaw = entry['ranges'];
  if (rangesRaw is! List || rangesRaw.isEmpty) {
    throw const FormatException('links[].ranges must be a non-empty array');
  }
  final ranges = List<PaneHyperlinkRange>.unmodifiable(
    rangesRaw.map((r) => _parseRange(r, frameWidth, frameHeight)),
  );
  return PaneHyperlink(url: url, ranges: ranges);
}

PaneHyperlinkRange _parseRange(Object? entry, int frameWidth, int frameHeight) {
  if (entry is! List || entry.length != 3) {
    throw const FormatException('range must be [row, startCol, endCol]');
  }
  final row = requiredIndex(entry[0], frameHeight, 'range row');
  final startCol = requiredIndex(entry[1], frameWidth, 'range startCol');
  final endCol = requiredIndex(entry[2], frameWidth, 'range endCol');
  if (startCol > endCol) {
    throw const FormatException('range startCol must be <= endCol');
  }
  return PaneHyperlinkRange(row: row, startCol: startCol, endCol: endCol);
}

/// 校验单个 `[row, "hex"]` 元素（重复行检测由调用方负责）。
(int, String) _parseRowHash(Object? entry, int frameHeight) {
  if (entry is! List || entry.length != 2) {
    throw const FormatException('rowHashes entry must be [row, hex]');
  }
  final row = requiredIndex(entry[0], frameHeight, 'rowHashes row');
  final hex = entry[1];
  if (hex is! String || !_fingerprintPattern.hasMatch(hex)) {
    throw const FormatException('rowHashes hex must be 16-digit lowercase hex');
  }
  return (row, hex);
}

/// 检查是否包含 C0 控制字符（0x00..0x1F）或 DEL（0x7F）。
bool _containsControlChar(String value) {
  for (final unit in value.codeUnits) {
    if (unit <= 0x1F || unit == 0x7F) return true;
  }
  return false;
}

/// 校验必填 u16 字段（供 [HerdrHyperlinkHelperManager] 与
/// [HerdrScrollbackLinkHelperManager] 共用的辅助函数）。
int requiredU16(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < 0 || value > kHerdrHyperlinkU16Max) {
    throw FormatException('$key must be a u16 (0..$kHerdrHyperlinkU16Max)');
  }
  return value;
}

/// 校验必填 bool 字段。
bool requiredBool(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! bool) throw FormatException('$key must be a bool');
  return value;
}

/// 校验满足 0 <= value < [bound] 的 u16 索引（用于 row < frameHeight、
/// col < frameWidth 的边界检查）。
int requiredIndex(Object? value, int bound, String label) {
  if (value is! int || value < 0 || value >= bound) {
    throw FormatException('$label must be in range 0..<$bound');
  }
  return value;
}
