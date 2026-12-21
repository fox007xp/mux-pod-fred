/// 终端文本选择的值类型与命中测试注册表。
///
/// Flutter 自带的 `SelectionArea` 在本项目的 Flutter 版本里对 `ListView`
/// 内的长按选字不生效，因此终端的选字由应用自己实现：端点用「行索引 + 行内
/// 字符偏移」表示，高亮由各行按区间绘制，复制时从纯文本行快照里截取。
library;

import 'package:flutter/widgets.dart';

/// 终端文本选择的端点：行索引 + 行内字符偏移。
@immutable
class TerminalTextPoint {
  const TerminalTextPoint({required this.line, required this.offset});

  /// 行索引（0-based，对应解析后的显示行）。
  final int line;

  /// 行内字符偏移（0-based，按字符计，不按显示列宽计）。
  final int offset;

  bool operator <(TerminalTextPoint other) =>
      line < other.line || (line == other.line && offset < other.offset);

  @override
  bool operator ==(Object other) =>
      other is TerminalTextPoint &&
      other.line == line &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(line, offset);

  @override
  String toString() => 'TerminalTextPoint($line, $offset)';
}

/// 某一行被选中的字符区间 `[start, end)`。
///
/// `continues` 为 true 表示选区在本行之后还要继续（换行被选中），行高亮要
/// 画到行尾之外。
typedef TerminalLineRange = ({int start, int end, bool continues});

/// 终端文本选择范围（[anchor] 是起手点，[focus] 是当前手指位置）。
@immutable
class TerminalTextSelection {
  const TerminalTextSelection({required this.anchor, required this.focus});

  final TerminalTextPoint anchor;
  final TerminalTextPoint focus;

  /// 靠前的端点。
  TerminalTextPoint get start => anchor < focus ? anchor : focus;

  /// 靠后的端点。
  TerminalTextPoint get end => anchor < focus ? focus : anchor;

  /// 起止重合（没有选中任何字符）。
  bool get isCollapsed => anchor == focus;

  /// 本行被选中的字符区间；本行不在选区内时返回 null。
  ///
  /// 端点偏移夹到 `[0, lineLength]` 以内。
  TerminalLineRange? rangeForLine(int line, {required int lineLength}) {
    if (line < start.line || line > end.line) return null;
    final s = line == start.line ? start.offset.clamp(0, lineLength) : 0;
    final e = line == end.line ? end.offset.clamp(0, lineLength) : lineLength;
    return (start: s, end: e, continues: line < end.line);
  }

  /// 选中的纯文本：行间以 `\n` 连接，每行去掉行尾空白。
  ///
  /// 端点行号越界时返回空串。
  String text(List<String> lines) {
    final s = start;
    final e = end;
    if (s.line < 0 || e.line >= lines.length || s.line > e.line) return '';
    if (s.line == e.line) {
      return _slice(lines[s.line], s.offset, e.offset);
    }
    final buffer = StringBuffer()
      ..write(_slice(lines[s.line], s.offset, lines[s.line].length));
    for (var i = s.line + 1; i < e.line; i++) {
      buffer
        ..write('\n')
        ..write(lines[i].trimRight());
    }
    buffer
      ..write('\n')
      ..write(_slice(lines[e.line], 0, e.offset));
    return buffer.toString();
  }

  static String _slice(String line, int start, int end) {
    final s = start.clamp(0, line.length);
    final e = end.clamp(s, line.length);
    return line.substring(s, e).trimRight();
  }
}

/// 行ウィジェット向命中测试注册表登记的接口。
abstract interface class AnsiTextProbeTarget {
  /// 是否可以参与解析（行 State 的 mounted 且已布局）。
  bool get isProbeValid;

  /// 本行的行索引。
  int get lineIndex;

  /// global 位置在本行垂直范围之外时的垂直距离；在范围内为 0。
  double verticalDistanceTo(Offset globalPosition);

  /// global 位置对应的本行字符偏移（水平方向夹到行首 / 行尾）。
  int resolveOffset(Offset globalPosition);

  /// 本行内 [offset] 字符边界在屏幕上的位置（行顶）；本行未布局时返回 null。
  Offset? globalPositionForOffset(int offset);
}

/// 行ウィジェットの登记与命中测试。
///
/// 行在 initState / dispose（以及登记对象变化时）自行登记 / 注销。解析时取
/// 垂直距离最近的已布局行；没有任何已布局行时返回 null。sync・no-throw。
class AnsiTextProbeRegistry {
  final Map<int, AnsiTextProbeTarget> _targets = <int, AnsiTextProbeTarget>{};

  /// 登记一行（同一行索引只保留最新登记的对象）。
  void register(AnsiTextProbeTarget target) =>
      _targets[target.lineIndex] = target;

  /// 注销一行（按对象身份匹配，行索引变化后也能正确移除）。
  void unregister(AnsiTextProbeTarget target) {
    _targets.removeWhere((_, value) => identical(value, target));
  }

  /// 取端点所在行（已布局时）返回该字符边界在屏幕上的位置。
  ///
  /// 端点所在行不在已布局范围内（滚出视口）时返回 null。
  Offset? globalPositionFor(TerminalTextPoint point) {
    final target = _targets[point.line];
    if (target == null || !target.isProbeValid) return null;
    return target.globalPositionForOffset(point.offset);
  }

  /// 把 global 位置解析成（行，字符偏移）。
  TerminalTextPoint? resolve(Offset globalPosition) {
    AnsiTextProbeTarget? best;
    var bestDistance = double.infinity;
    for (final target in _targets.values) {
      if (!target.isProbeValid) continue;
      final distance = target.verticalDistanceTo(globalPosition);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = target;
        if (distance == 0) break;
      }
    }
    if (best == null) return null;
    return TerminalTextPoint(
      line: best.lineIndex,
      offset: best.resolveOffset(globalPosition),
    );
  }
}
