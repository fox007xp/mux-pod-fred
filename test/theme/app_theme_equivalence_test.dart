// 主题等价性回归测试（基于固定 golden fixture 快照对比）。
//
// 背景：在按职责重构的
// 迁移过程中，已用临时测试确认原 HEAD 内联构建器与新构建器（AppThemePalette + AppThemeBuilder）的
// 输出在深度字段对比下 diff 为 0。把该
//「已验证基准状态」固化为 fixture（深度快照），用于捕捉后续对色板与
// 构建器修改引起的任何字段级回归。
//
// 固定对象:
// - colorScheme 的全部颜色字段（含 brightness 共 34 个字段）
// - 全部子主题：appBar / FAB / card / input / bottomNav / navBar / divider /
//   icon / textButton / elevatedButton / segmented / snackBar / dialog /
//   popupMenu / bottomSheet / switch / textTheme（15 种文字样式全字段）
// - 原重构涉及的 6 处结构差异（FAB elevation 与前景色、elevatedButton 前景色、
//   segmented 未选中背景、enabledBorder、有无 switchTheme）均已包含在上面快照中
// - WidgetStateProperty 类型统一解析 {default, disabled, selected, hovered, focused,
//   pressed, disabled+selected} 各状态下的取值后再固化（用 _ResolvedProp 记录）
//
// 重新生成 fixture 的方法：
//   1. 在临时测试中调用本文件的 buildFixtureSnapshot，
//      把输出写入 test/theme/fixtures/theme_{dark,light}.txt
//   2. 仔细审查 diff，确认都是预期内的改动后再提交
//
// 为保证输出确定性所做的处理：
// - WidgetStateProperty.resolveWith 未实现按值比较的 ==（Flutter SDK 的
//   _WidgetStatePropertyWith 没有重写 operator==），因此改用固定状态集
//   求值记录的 _ResolvedProp 包装后再转成字符串
// - toString(minLevel: DebugLevel.debug) 输出里包含实例身份
//   哈希后缀（ClassName#xxxxx 的 #xxxxx），每次运行都不同，需统一剔除
// - 确定性已验证：连续生成两次快照对比 diff 为 0
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';

/// 把 resolveWith 属性替换为「固定状态集合 × 对应求值结果」的记录结构，
/// 使其可序列化为确定性 fixture 的包装器。
class _ResolvedProp<T> implements WidgetStateProperty<T> {
  _ResolvedProp(WidgetStateProperty<T> original, this._battery)
    : _original = original,
      _resolved = {for (final s in _battery) s: original.resolve(s)};

  final WidgetStateProperty<T> _original;
  final List<Set<WidgetState>> _battery;
  final Map<Set<WidgetState>, T> _resolved;

  @override
  T resolve(Set<WidgetState> states) => _resolved.containsKey(states)
      ? _resolved[states]!
      : _original.resolve(states);

  @override
  String toString() {
    final buf = StringBuffer('Prop[');
    var first = true;
    for (final s in _battery) {
      if (!first) buf.write(' | ');
      first = false;
      final names = (s.map((e) => e.name).toList()..sort()).join(',');
      buf.write('$names => ${_resolved[s]}');
    }
    buf.write(']');
    return buf.toString();
  }
}

/// 固定状态集合（用于展开 WidgetStateProperty 的状态组合）。
const _battery = <Set<WidgetState>>[
  <WidgetState>{}, // default
  {WidgetState.disabled},
  {WidgetState.selected},
  {WidgetState.hovered},
  {WidgetState.focused},
  {WidgetState.pressed},
  {WidgetState.disabled, WidgetState.selected},
];

WidgetStateProperty<T>? _wrap<T>(WidgetStateProperty<T>? prop) =>
    prop is WidgetStateProperty<T> ? _ResolvedProp<T>(prop, _battery) : null;

/// 把 resolveWith 属性替换为记录型后的「规范化主题」。
ThemeData _normalized(ThemeData theme) {
  final nav = theme.navigationBarTheme;
  final seg = theme.segmentedButtonTheme;
  final sw = theme.switchTheme;
  return theme.copyWith(
    navigationBarTheme: nav.copyWith(
      labelTextStyle: _wrap(nav.labelTextStyle),
      iconTheme: _wrap(nav.iconTheme),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: seg.style?.copyWith(
        backgroundColor: _wrap(seg.style!.backgroundColor),
        foregroundColor: _wrap(seg.style!.foregroundColor),
      ),
    ),
    switchTheme: sw.copyWith(
      thumbColor: _wrap(sw.thumbColor),
      trackColor: _wrap(sw.trackColor),
    ),
  );
}

/// 剔除实例身份哈希后缀（每次运行都会变化的 #xxxxx）。
String _stripHashes(String s) => s.replaceAll(RegExp(r'#[0-9a-f]{4,5}'), '');

/// Diagnosticable 对象按 debug 级别格式化，普通值直接 toString。
String _dump(Object? o) {
  final s = o is Diagnosticable
      ? (o as dynamic).toString(minLevel: DiagnosticLevel.debug)
      : o.toString();
  return _stripHashes(s);
}

/// 构建基准 fixture 快照。
/// （重新生成 fixture 时，把本函数输出保存到 test/theme/fixtures/*.txt）
String buildFixtureSnapshot(ThemeData theme, String mode) {
  final t = _normalized(theme);
  final buf = StringBuffer();
  void section(String name, Object? value) {
    buf.writeln('## $name ($mode)');
    buf.writeln(_dump(value));
    buf.writeln();
  }

  section('brightness', t.brightness);
  section('useMaterial3', t.useMaterial3);
  section('scaffoldBackgroundColor', t.scaffoldBackgroundColor);
  section('colorScheme', t.colorScheme);
  section('appBarTheme', t.appBarTheme);
  section('floatingActionButtonTheme', t.floatingActionButtonTheme);
  section('cardTheme', t.cardTheme);
  section('inputDecorationTheme', t.inputDecorationTheme);
  section('bottomNavigationBarTheme', t.bottomNavigationBarTheme);
  section('navigationBarTheme', t.navigationBarTheme);
  section('dividerTheme', t.dividerTheme);
  section('iconTheme', t.iconTheme);
  section('textButtonTheme', t.textButtonTheme);
  section('elevatedButtonTheme', t.elevatedButtonTheme);
  section('segmentedButtonTheme', t.segmentedButtonTheme);
  section('snackBarTheme', t.snackBarTheme);
  section('dialogTheme', t.dialogTheme);
  section('popupMenuTheme', t.popupMenuTheme);
  section('bottomSheetTheme', t.bottomSheetTheme);
  section('switchTheme', t.switchTheme);
  section('textTheme(15 styles)', t.textTheme);
  return buf.toString();
}

String _fixture(String name) =>
    File('test/theme/fixtures/$name').readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('golden fixture（对应已验证基准状态的深度快照）', () {
    test('深色主题：AppTheme.dark 与基准文件 theme_dark.txt 完全一致', () {
      expect(
        buildFixtureSnapshot(AppTheme.dark, 'dark'),
        _fixture('theme_dark.txt'),
      );
    });

    test('浅色主题：AppTheme.light 与基准文件 theme_light.txt 完全一致', () {
      expect(
        buildFixtureSnapshot(AppTheme.light, 'light'),
        _fixture('theme_light.txt'),
      );
    });
  });
}
