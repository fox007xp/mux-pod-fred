// inventory: HERDR-CARET-SNAPSHOT-000
/// herdr-caret-helper 以 stdout 的单行 JSON 返回的光标快照的
/// 模型与校验。
///
/// helper JSON 输出（Phase 3 约定）:
/// ```json
/// {"cursor":{"x":<u16>,"y":<u16>,"visible":<bool>,"shape":<u8>}|null,
///  "frameWidth":<u16>,"frameHeight":<u16>,"protocolVersion":17|20,"paneId":"<str>"}
/// ```
///
/// - `cursor: null` 表示「光标不可见」这一合法观测
///   （[visible] == false，位置未知，因此 [x]/[y] 为 null）。
/// - 位置是 0-based 的 u16。为了区分合法的 `(0, 0)` 与「未知」，
///   [x]/[y] 设为 nullable（计划 L5: nullable snapshot）。
/// - 越界坐标、非法 protocol、损坏的 JSON、pane ID 不一致都不做 clamp，
///   直接判为校验失败（[FormatException]）。
library;

import 'dart:convert';

import '../herdr_version.dart';

/// u16 的上限（x / y / frameWidth / frameHeight 共用）。
const int kHerdrCaretU16Max = 0xFFFF;

/// u8 的上限（shape / DECSCUSR 对应值）。
const int kHerdrCaretShapeMax = 0xFF;

/// helper stdout 的最大长度（由 manager 侧截断，这里引用默认值）。
const int kHerdrCaretMaxStdoutBytes = 64 * 1024;

/// 光标位置快照。
class HerdrCaretSnapshot {
  /// 光标 X（0-based，以字符单元格为单位）。未知时为 null。
  final int? x;

  /// 光标 Y（0-based，以字符单元格为单位）。未知时为 null。
  final int? y;

  /// 光标是否正在显示。
  ///
  /// `cursor: null` 或 `visible: false` 时为 false。该状态会一直保留到
  /// 绘制层，用于不绘制 MuxPod 侧的光标。
  final bool visible;

  /// DECSCUSR 对应的光标形状（u8）。
  final int shape;

  /// 获取时刻的 frame 宽度（字符单元格数，用于校验）。
  final int frameWidth;

  /// 获取时刻的 frame 高度（字符单元格数，用于校验）。
  final int frameHeight;

  /// helper 所说的 protocol 编号（17 或 20）。
  final int protocolVersion;

  /// 目标 pane ID（实际值 `wN:pN`，按 opaque 持有）。
  final String paneId;

  /// 观测时刻。
  final DateTime capturedAt;

  const HerdrCaretSnapshot({
    required this.x,
    required this.y,
    required this.visible,
    required this.shape,
    required this.frameWidth,
    required this.frameHeight,
    required this.protocolVersion,
    required this.paneId,
    required this.capturedAt,
  });

  /// 光标是否不可见（绘制层用它判断是否不绘制光标）。
  bool get isHidden => !visible;

  /// 位置是否已知（观测到 `cursor: null` 时为 false）。
  bool get hasPosition => x != null && y != null;

  /// 从 helper 的单行 JSON 解析并校验。
  ///
  /// [expectedPaneId]: 请求的 pane ID。与 helper 响应不一致时
  /// 抛 [FormatException]（用于检测 stale / 错误响应）。
  /// [capturedAt]: 观测时刻（省略时用 [DateTime.now]）。
  ///
  /// 校验失败（损坏 JSON、越界坐标、非法 protocol、pane 不一致）时
  /// 抛 [FormatException]（不做 clamp）。
  static HerdrCaretSnapshot fromHelperJson(
    String json, {
    required String expectedPaneId,
    DateTime? capturedAt,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException catch (e) {
      throw FormatException('Helper output is not valid JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Helper output is not a JSON object');
    }

    final int? x;
    final int? y;
    final bool visible;
    final int shape;
    final cursor = decoded['cursor'];
    if (cursor == null) {
      // 「光标不可见」的合法观测: 位置按未知处理。
      x = null;
      y = null;
      visible = false;
      shape = 0;
    } else if (cursor is Map<String, dynamic>) {
      x = _requiredU16(cursor, 'x');
      y = _requiredU16(cursor, 'y');
      visible = _requiredBool(cursor, 'visible');
      shape = _requiredU8(cursor, 'shape');
    } else {
      throw const FormatException('cursor must be an object or null');
    }

    final frameWidth = _requiredU16(decoded, 'frameWidth');
    final frameHeight = _requiredU16(decoded, 'frameHeight');

    final protocolVersion = decoded['protocolVersion'];
    if (protocolVersion is! int ||
        !isHerdrCaretProtocolSupported(protocolVersion)) {
      throw FormatException('Unsupported protocolVersion: $protocolVersion');
    }

    final paneId = decoded['paneId'];
    if (paneId is! String || !isValidPaneId(paneId)) {
      throw const FormatException('Invalid paneId in helper output');
    }
    if (paneId != expectedPaneId) {
      throw FormatException('Pane id mismatch in helper output');
    }

    return HerdrCaretSnapshot(
      x: x,
      y: y,
      visible: visible,
      shape: shape,
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      protocolVersion: protocolVersion,
      paneId: paneId,
      capturedAt: capturedAt ?? DateTime.now(),
    );
  }

  /// pane ID 的格式校验（长度 1..64、可打印 ASCII、无控制字符）。
  static bool isValidPaneId(String paneId) {
    if (paneId.isEmpty || paneId.length > 64) return false;
    for (final unit in paneId.codeUnits) {
      if (unit < 0x20 || unit > 0x7E) return false;
    }
    return true;
  }

  static int _requiredU16(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! int || value < 0 || value > kHerdrCaretU16Max) {
      throw FormatException('$key must be a u16 (0..$kHerdrCaretU16Max)');
    }
    return value;
  }

  static int _requiredU8(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! int || value < 0 || value > kHerdrCaretShapeMax) {
      throw FormatException('$key must be a u8 (0..$kHerdrCaretShapeMax)');
    }
    return value;
  }

  static bool _requiredBool(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is! bool) throw FormatException('$key must be a bool');
    return value;
  }

  @override
  String toString() =>
      'HerdrCaretSnapshot(paneId=$paneId, '
      '${x == null ? 'pos=unknown' : 'pos=($x,$y)'}, '
      'visible=$visible, shape=$shape, '
      'frame=${frameWidth}x$frameHeight, protocol=$protocolVersion, '
      'at=${capturedAt.toIso8601String()})';
}
