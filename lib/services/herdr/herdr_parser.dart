// inventory: HERDR-PARSER-000
/// 将 herdr CLI 的 JSON 输出解析为 DTO。
///
/// 输出格式基于 G4 实测留存的证据样本
///（如 `/tmp/herdr-lab/work/evidence/read/12_api_snapshot.json`）。
/// 容许字段缺失，但结构非法时抛 [FormatException]。
library;

import 'dart:convert';

import 'herdr_models.dart';

// inventory: HERDR-PARSER-STATUS-001
/// `herdr status --json` 的解析器。
class HerdrStatusParser {
  HerdrStatusParser._();

  /// 输出格式:
  /// `{"client":{"version":..,"protocol":17,..},"server":{"status":..,"protocol":17,..},"update":{..}}`
  static HerdrStatus parse(String json) {
    final decoded = _decodeObject(json);
    final client = decoded['client'];
    final server = decoded['server'];
    return HerdrStatus(
      clientVersion: _asString(client, 'version'),
      clientProtocol: _asInt(client, 'protocol'),
      serverVersion: _asString(server, 'version'),
      serverProtocol: _asInt(server, 'protocol'),
      serverStatus: _asString(server, 'status'),
      running: _asBool(server, 'running'),
      compatible: _asBool(server, 'compatible'),
      socket: _asString(server, 'socket'),
    );
  }
}

// inventory: HERDR-PARSER-SNAPSHOT-001
/// `herdr api snapshot` 的解析器。
class HerdrSnapshotParser {
  HerdrSnapshotParser._();

  /// 输出格式:
  /// `{"id":"cli:api:snapshot","result":{"snapshot":{..},"type":"session_snapshot"}}`
  static HerdrSnapshot parse(String json) {
    final decoded = _decodeObject(json);
    final result = decoded['result'];
    final snapshot = _asMap(result, 'snapshot');

    final workspaces = _asList(
      snapshot,
      'workspaces',
    ).map(_parseWorkspace).toList();
    final tabs = _asList(
      snapshot,
      'tabs',
    ).map((raw) => _parseTab(raw)).toList();
    final panes = _asList(
      snapshot,
      'panes',
    ).map((raw) => _parsePane(raw)).toList();

    return HerdrSnapshot(
      protocol: _asInt(snapshot, 'protocol'),
      version: _asString(snapshot, 'version') ?? '',
      focusedWorkspaceId: _asString(snapshot, 'focused_workspace_id'),
      focusedTabId: _asString(snapshot, 'focused_tab_id'),
      focusedPaneId: _asString(snapshot, 'focused_pane_id'),
      workspaces: workspaces,
      tabs: tabs,
      panes: panes,
      layouts: _parseLayouts(snapshot),
    );
  }

  // inventory: HERDR-PARSER-LAYOUT-001
  /// 单独解析变更响应中的 `layout` 对象。
  ///
  /// 用于 resize/zoom/focus/edges 响应里的 `result.<op>.layout`（T0 实测⑥）。
  static HerdrLayout parseLayoutMap(Map<String, dynamic> map) =>
      _parseLayout(map);
}

// inventory: HERDR-PARSER-LAYOUT-002
/// 解析 `layouts[]` 数组（允许缺失或为空）。
///
/// 键不存在或为空数组时返回空列表（允许缺失）。
List<HerdrLayout> _parseLayouts(dynamic parent) {
  return _asListOrEmpty(parent, 'layouts').map(_parseLayout).toList();
}

// inventory: HERDR-PARSER-LAYOUT-003
/// 解析 layout 对象（缺失字段用默认值补齐）。
HerdrLayout _parseLayout(dynamic raw) {
  final map = _requireMap(raw, 'layout');
  final area = _asMapOrNull(map, 'area');
  return HerdrLayout(
    area: area == null ? const HerdrRect() : _parseRect(area),
    focusedPaneId: _asString(map, 'focused_pane_id'),
    panes: _asListOrEmpty(map, 'panes').map(_parseLayoutPane).toList(),
    splits: _asListOrEmpty(map, 'splits').map(_parseLayoutSplit).toList(),
    tabId: _asString(map, 'tab_id'),
    workspaceId: _asString(map, 'workspace_id'),
    zoomed: _asBool(map, 'zoomed'),
  );
}

// inventory: HERDR-PARSER-LAYOUT-004
/// 解析 rect 对象（缺失字段补 0）。
HerdrRect _parseRect(Map<String, dynamic> map) {
  return HerdrRect(
    x: _asInt(map, 'x'),
    y: _asInt(map, 'y'),
    width: _asInt(map, 'width'),
    height: _asInt(map, 'height'),
  );
}

HerdrLayoutPane _parseLayoutPane(dynamic raw) {
  final map = _requireMap(raw, 'layout pane');
  final rect = _asMapOrNull(map, 'rect');
  return HerdrLayoutPane(
    paneId: _requireString(map, 'pane_id'),
    focused: _asBool(map, 'focused'),
    rect: rect == null ? const HerdrRect() : _parseRect(rect),
  );
}

HerdrLayoutSplit _parseLayoutSplit(dynamic raw) {
  final map = _requireMap(raw, 'layout split');
  final rect = _asMapOrNull(map, 'rect');
  return HerdrLayoutSplit(
    direction: _asString(map, 'direction') ?? '',
    id: _asString(map, 'id') ?? '',
    ratio: _asDouble(map, 'ratio'),
    rect: rect == null ? const HerdrRect() : _parseRect(rect),
  );
}

// inventory: HERDR-PARSER-PANE-CONTENT-001
/// `herdr pane read` 输出的解析器。
///
/// 输出可以是纯文本或带 ANSI 转义（`--raw`），统一保留原始字符串构建
/// [HerdrPaneContent]。去掉末尾换行后按行切分。通过 `--raw` 获取时 [ansi] 为 true；
/// 即使内容本身含 ANSI 转义也一并检测并补全 [HerdrPaneContent.hasAnsi]（两者兼容）。
class HerdrPaneContentParser {
  HerdrPaneContentParser._();

  /// 用于简易检测 ANSI CSI（`ESC [`）起始转义序列的正则。
  static final RegExp _ansiEscape = RegExp(r'\x1b\[[0-9;?]*[ -/]*[@-~]');

  /// 将输出转换为 [HerdrPaneContent]。
  static HerdrPaneContent parse(String output, {bool ansi = false}) {
    final processed = output.endsWith('\n')
        ? output.substring(0, output.length - 1)
        : output;
    final lines = processed.isEmpty ? const <String>[] : processed.split('\n');
    return HerdrPaneContent(
      lines: lines,
      rawText: processed,
      hasAnsi: ansi || _ansiEscape.hasMatch(processed),
    );
  }
}

// ===== shared helpers =====

HerdrWorkspace _parseWorkspace(dynamic raw) {
  final map = _requireMap(raw, 'workspace');
  return HerdrWorkspace(
    id: _requireString(map, 'workspace_id'),
    label: _asString(map, 'label') ?? '',
    number: _asInt(map, 'number'),
    focused: _asBool(map, 'focused'),
    agentStatus: _asString(map, 'agent_status') ?? 'unknown',
    paneCount: _asInt(map, 'pane_count'),
    tabCount: _asInt(map, 'tab_count'),
    activeTabId: _asString(map, 'active_tab_id'),
  );
}

HerdrTab _parseTab(dynamic raw) {
  final map = _requireMap(raw, 'tab');
  return HerdrTab(
    id: _requireString(map, 'tab_id'),
    workspaceId: _requireString(map, 'workspace_id'),
    label: _asString(map, 'label'),
    number: _asInt(map, 'number'),
    focused: _asBool(map, 'focused'),
    agentStatus: _asString(map, 'agent_status') ?? 'unknown',
    paneCount: _asInt(map, 'pane_count'),
  );
}

HerdrPane _parsePane(dynamic raw) {
  final map = _requireMap(raw, 'pane');
  return HerdrPane(
    id: _requireString(map, 'pane_id'),
    workspaceId: _requireString(map, 'workspace_id'),
    tabId: _requireString(map, 'tab_id'),
    focused: _asBool(map, 'focused'),
    agentStatus: _asString(map, 'agent_status') ?? 'unknown',
    cwd: _asString(map, 'cwd'),
    foregroundCwd: _asString(map, 'foreground_cwd'),
    revision: _asInt(map, 'revision'),
    terminalId: _asString(map, 'terminal_id'),
    // viewport_rows 只是用于回退的可选值，因此即使 `scroll` 缺失或格式不对
    // 也不能让整个 pane 解析失败（_asMapOrNullSafe / _asIntOrNullSafe 不抛异常）。
    viewportRows: _asIntOrNullSafe(
      _asMapOrNullSafe(map, 'scroll'),
      'viewport_rows',
    ),
  );
}

Map<String, dynamic> _decodeObject(String json) {
  final decoded = jsonDecode(json);
  if (decoded is! Map<String, dynamic>) {
    throw FormatException('Expected a JSON object');
  }
  return decoded;
}

Map<String, dynamic> _requireMap(dynamic value, String label) {
  if (value is! Map<String, dynamic>) {
    throw FormatException('Expected $label to be a JSON object');
  }
  return value;
}

Map<String, dynamic> _asMap(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value is! Map<String, dynamic>) {
    throw FormatException('Expected "$key" to be a JSON object');
  }
  return value;
}

List<dynamic> _asList(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value is! List) {
    throw FormatException('Expected "$key" to be a JSON array');
  }
  return value;
}

/// 允许缺失、null 或空的列表读取（用于 layouts / layout.panes / layout.splits）。
List<dynamic> _asListOrEmpty(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return const [];
  if (value is List) return value;
  throw FormatException('Expected "$key" to be a JSON array');
}

/// 允许缺失或 null 的对象读取（没有则返回 null）。
Map<String, dynamic>? _asMapOrNull(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return null;
  if (value is Map<String, dynamic>) return value;
  throw FormatException('Expected "$key" to be a JSON object');
}

String? _asString(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException('Expected "$key" to be a string');
}

/// 无论是缺失还是类型不符都返回 null（不抛异常）的对象读取。
///
/// 与 [_asMapOrNull] 不同，键对应的值不是对象时也不抛异常
///（herdr OSC 8 超链接实验功能：像 `scroll` 这种仅供回退的字段
/// 即便损坏，也不让它导致整个 pane 的解析失败）。
Map<String, dynamic>? _asMapOrNullSafe(dynamic parent, String key) {
  if (parent is! Map<String, dynamic>) return null;
  final value = parent[key];
  return value is Map<String, dynamic> ? value : null;
}

/// 无论是缺失还是类型不符都返回 null（不抛异常）的整数读取。
///
/// 与 [_asInt] 不同，缺失时返回 null 而不是 0（用类型区分「缺失」与「真实为 0」，
/// herdr OSC 8 超链接实验功能）。
///
/// 非 `int`（包括 `double`）一律返回 null：因为 `num.toInt()` 对非有限 double
///（如 `1e400` 等以指数形式出现在 JSON 里的值）会抛 `UnsupportedError`，
/// 作为回退字段太危险；同时静默截断小数（如 `5.7`）也违背「只接受整数」的约定，
/// 所以只接受 `int`。
int? _asIntOrNullSafe(dynamic parent, String key) {
  if (parent is! Map<String, dynamic>) return null;
  final value = parent[key];
  return value is int ? value : null;
}

int _asInt(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return 0;
  if (value is int) return value;
  if (value is num) return value.toInt();
  throw FormatException('Expected "$key" to be an integer');
}

double _asDouble(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return 0;
  if (value is num) return value.toDouble();
  throw FormatException('Expected "$key" to be a number');
}

bool _asBool(dynamic parent, String key) {
  final value = (parent is Map<String, dynamic>) ? parent[key] : null;
  if (value == null) return false;
  if (value is bool) return value;
  throw FormatException('Expected "$key" to be a boolean');
}

String _requireString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is String) return value;
  throw FormatException('Expected "$key" to be a string');
}
