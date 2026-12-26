// inventory: HERDR-RESULT-000
/// 提供 mutation 响应的值类型 [HerdrMutationResult]，以及从响应 stdout 抽取值的
/// 静态解析器（[HerdrMutationResult.parse]）。无依赖的最底层。
library;

import 'dart:convert';

import 'herdr_models.dart';
import 'herdr_parser.dart';

// inventory: HERDR-ADAPTER-020
/// mutation 执行结果。
///
/// `changed:false`（分割边界外的 resize / 无相邻 pane 的 focus 等）不是失败，
/// 而表示 **soft 失败**（信息通知）（S4 分类）。
class HerdrMutationResult {
  /// 状态是否发生变化。
  ///
  /// `changed:false`（resize 的 `reason:"unchanged"` / focus 的
  /// `reason:"no_neighbor"` 等）时为 false。stdout 为空的成功
  /// （send-text / send-keys / close / split / rename）为 true。
  final bool changed;

  /// 响应的 `reason`（`no_neighbor` / `unchanged` 等，没有则为 null）。
  final String? reason;

  /// 响应中包含的布局（resize/zoom/focus/edges，没有则为 null）。
  final HerdrLayout? layout;

  const HerdrMutationResult({this.changed = true, this.reason, this.layout});

  /// 没有相邻 pane（soft 失败、信息通知）。
  bool get isNoNeighbor => reason == 'no_neighbor';

  /// 因处于分割边界而未变更（soft 失败、信息通知）。
  bool get isUnchanged => !changed;

  @override
  String toString() =>
      'HerdrMutationResult(changed: $changed, reason: $reason, '
      'layout: ${layout == null ? 'null' : 'present'})';

  /// 从 mutation 响应的 stdout 抽取 [HerdrMutationResult]。
  ///
  /// - stdout 为空 → `changed:true` 的纯成功（R7）。
  /// - stdout 不是 JSON / 结构不符预期 → 尊重 rc=0，视为纯成功。
  /// - 応答形式（T0 実測 4-c/5-a/5-b/6-a）:
  ///   `{"result":{"resize":{"changed":..,"reason":..,"layout":{..}},"type":..}}`
  ///   操作子对象取拥有 `changed` / `zoom_changed` / `layout` 之一的那个
  ///   （resize / focus / zoom / edges 通用）。
  static HerdrMutationResult parse(String stdout) {
    if (stdout.trim().isEmpty) return const HerdrMutationResult();
    final Object? decoded;
    try {
      decoded = jsonDecode(stdout);
    } catch (_) {
      return const HerdrMutationResult();
    }
    if (decoded is! Map<String, dynamic>) return const HerdrMutationResult();
    final result = decoded['result'];
    if (result is! Map<String, dynamic>) return const HerdrMutationResult();

    Map<String, dynamic>? op;
    for (final entry in result.entries) {
      final value = entry.value;
      if (value is Map<String, dynamic> &&
          (value.containsKey('changed') ||
              value.containsKey('zoom_changed') ||
              value.containsKey('layout'))) {
        op = value;
        break;
      }
    }
    if (op == null) return const HerdrMutationResult();

    final changedRaw = op['changed'] ?? op['zoom_changed'];
    final changed = changedRaw is bool ? changedRaw : true;
    final reasonRaw = op['reason'];
    HerdrLayout? layout;
    final layoutRaw = op['layout'];
    if (layoutRaw is Map<String, dynamic>) {
      try {
        layout = HerdrSnapshotParser.parseLayoutMap(layoutRaw);
      } on FormatException {
        // 允许响应 layout 缺失（优先相信 rc=0、R7）。
        layout = null;
      }
    }
    return HerdrMutationResult(
      changed: changed,
      reason: reasonRaw is String ? reasonRaw : null,
      layout: layout,
    );
  }
}
