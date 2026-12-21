// 终端文本选择模型（端点 / 行区间 / 纯文本提取 / 命中测试注册表）的单元测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_selection.dart';

class _FakeTarget implements AnsiTextProbeTarget {
  _FakeTarget({
    required this.lineIndex,
    required this.top,
    required this.bottom,
    required this.length,
  });

  @override
  final int lineIndex;
  final double top;
  final double bottom;
  final int length;

  bool valid = true;

  @override
  bool get isProbeValid => valid;

  @override
  double verticalDistanceTo(Offset globalPosition) {
    if (globalPosition.dy < top) return top - globalPosition.dy;
    if (globalPosition.dy > bottom) return globalPosition.dy - bottom;
    return 0;
  }

  @override
  int resolveOffset(Offset globalPosition) =>
      (globalPosition.dx ~/ 10).clamp(0, length);

  @override
  Offset? globalPositionForOffset(int offset) => Offset(offset * 10.0, top);
}

void main() {
  group('TerminalTextSelection', () {
    test('单行区间', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 2),
        focus: TerminalTextPoint(line: 0, offset: 7),
      );
      expect(sel.rangeForLine(0, lineLength: 11), (
        start: 2,
        end: 7,
        continues: false,
      ));
      expect(sel.rangeForLine(1, lineLength: 7), isNull);
      expect(sel.isCollapsed, isFalse);
    });

    test('多行区间（起止反向）：中间行整行选中并标记换行', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 2, offset: 1),
        focus: TerminalTextPoint(line: 0, offset: 3),
      );
      expect(sel.rangeForLine(0, lineLength: 11), (
        start: 3,
        end: 11,
        continues: true,
      ));
      expect(sel.rangeForLine(1, lineLength: 7), (
        start: 0,
        end: 7,
        continues: true,
      ));
      expect(sel.rangeForLine(2, lineLength: 3), (
        start: 0,
        end: 1,
        continues: false,
      ));
      expect(sel.rangeForLine(3, lineLength: 5), isNull);
    });

    test('区间端点夹到行长以内', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 4),
        focus: TerminalTextPoint(line: 0, offset: 99),
      );
      expect(sel.rangeForLine(0, lineLength: 11), (
        start: 4,
        end: 11,
        continues: false,
      ));
    });

    test('折叠选择不产生区间', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 3),
        focus: TerminalTextPoint(line: 0, offset: 3),
      );
      expect(sel.isCollapsed, isTrue);
      expect(sel.text(const ['hello']), '');
    });

    test('纯文本：单行', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 2),
        focus: TerminalTextPoint(line: 0, offset: 7),
      );
      expect(sel.text(const ['hello world']), 'llo w');
    });

    test('纯文本：多行以换行连接，并去掉每行行尾空白', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 2),
        focus: TerminalTextPoint(line: 2, offset: 3),
      );
      expect(sel.text(const ['hello   ', 'foo', 'baz qux']), 'llo\nfoo\nbaz');
    });

    test('纯文本：端点行号越界时返回空串', () {
      const sel = TerminalTextSelection(
        anchor: TerminalTextPoint(line: 0, offset: 0),
        focus: TerminalTextPoint(line: 5, offset: 1),
      );
      expect(sel.text(const ['hello']), '');
    });
  });

  group('AnsiTextProbeRegistry', () {
    test('命中行内：返回该行与字符偏移', () {
      final registry = AnsiTextProbeRegistry()
        ..register(_FakeTarget(lineIndex: 0, top: 0, bottom: 20, length: 11))
        ..register(_FakeTarget(lineIndex: 1, top: 20, bottom: 40, length: 7));

      expect(
        registry.resolve(const Offset(35, 10)),
        const TerminalTextPoint(line: 0, offset: 3),
      );
      expect(
        registry.resolve(const Offset(5, 30)),
        const TerminalTextPoint(line: 1, offset: 0),
      );
    });

    test('行外：取垂直距离最近的行，偏移夹到行首/行尾', () {
      final registry = AnsiTextProbeRegistry()
        ..register(_FakeTarget(lineIndex: 0, top: 0, bottom: 20, length: 11))
        ..register(_FakeTarget(lineIndex: 1, top: 20, bottom: 40, length: 7));

      expect(
        registry.resolve(const Offset(500, 45)),
        const TerminalTextPoint(line: 1, offset: 7),
      );
      expect(
        registry.resolve(const Offset(-30, -5)),
        const TerminalTextPoint(line: 0, offset: 0),
      );
    });

    test('注销后不再参与解析；没有注册行时返回 null', () {
      final target = _FakeTarget(lineIndex: 0, top: 0, bottom: 20, length: 11);
      final registry = AnsiTextProbeRegistry()..register(target);
      registry.unregister(target);
      expect(registry.resolve(const Offset(5, 5)), isNull);
    });

    test('失效的行（未挂载）不参与解析', () {
      final target = _FakeTarget(lineIndex: 0, top: 0, bottom: 20, length: 11)
        ..valid = false;
      final registry = AnsiTextProbeRegistry()..register(target);
      expect(registry.resolve(const Offset(5, 5)), isNull);
    });
  });
}
