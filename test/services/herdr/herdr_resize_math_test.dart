import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import 'package:flutter_muxpod/services/herdr/herdr_resize_math.dart';
import 'package:flutter_test/flutter_test.dart';

// 期望值依据 herdr CLI 0.7.5 实测契约（resize_conversion_notes.md §A/C/D/E·C-2）。
// 本测试固定契约：「目标 share 始终增加 min(amount, 0.5)，并钳制在 [0.1,0.9]」。
void main() {
  group('PaneResizeMath.applyDelta', () {
    test('实测值：上限钳制 [0.1,0.9] 使 0.95 变为 0.9', () {
      expect(PaneResizeMath.applyDelta(0.75, 0.2), 0.9);
    });

    test('实测值: delta 上限 0.5 適用（0.1 + min(0.7, 0.5) = 0.6）', () {
      expect(PaneResizeMath.applyDelta(0.1, 0.7), 0.6);
    });

    test('实测值：每次增长 0.05（0.5 → 0.55 → 0.6 → 0.65）', () {
      // 由于 IEEE754 累积误差，用浮点比较（closeTo）固定断言。
      // 后端（herdr CLI）在 JSON 中输出未经四舍五入的误差值，实测也有 0.65000004 等
      // 实测如此（notes §A）。PaneResizeMath 采用与后端一致的纯函数公式，因此
      // 不做四舍五入，验证结果与概念值 0.55 / 0.6 / 0.65 相等。
      expect(PaneResizeMath.applyDelta(0.5, 0.05), closeTo(0.55, 1e-9));
      expect(PaneResizeMath.applyDelta(0.55, 0.05), closeTo(0.6, 1e-9));
      expect(PaneResizeMath.applyDelta(0.6, 0.05), closeTo(0.65, 1e-9));
    });

    test('不接受负值：amount <= 0 视为无变化（delta 0）', () {
      // UI 约定只发送正值。由此杜绝负值异常（符号错误导致的反向扩大）
      // 从结构上排除误改，此处固定该行为。
      expect(PaneResizeMath.applyDelta(0.5, 0.0), 0.5);
      expect(PaneResizeMath.applyDelta(0.5, -0.3), 0.5);
    });

    test('下限钳制 [0.1,0.9]：0.05 被抬升为 0.1', () {
      expect(PaneResizeMath.applyDelta(0.05, 0.05), 0.1);
    });

    test('边界值：从 0.9 继续相加保持 0.9', () {
      expect(PaneResizeMath.applyDelta(0.9, 0.1), 0.9);
    });
  });

  group('PaneResizeMath.cellsFor', () {
    test('实测值: round(ratio × container)', () {
      expect(PaneResizeMath.cellsFor(0.5, 78), 39);
      expect(PaneResizeMath.cellsFor(0.55, 78), 43); // 42.9 → 43
      expect(
        PaneResizeMath.cellsFor(0.75, 78),
        59,
      ); // 58.5 → 59（half away from zero）
    });

    test('除零保护：container <= 0 返回 null', () {
      expect(PaneResizeMath.cellsFor(0.5, 0), isNull);
      expect(PaneResizeMath.cellsFor(0.5, -10), isNull);
    });
  });

  group('PaneResizeMath.estimateRatio', () {
    test('横向 2 个 pane：按宽度比例推算', () {
      const p1 = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 50,
        height: 20,
      );
      const p2 = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 50,
        top: 0,
        width: 50,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(p1, [p1, p2]), 0.5);
      expect(PaneResizeMath.estimateRatio(p2, [p1, p2]), 0.5);
    });

    test('非 0 起点 fixture 经归一化也得到相同比例', () {
      const p1 = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 26,
        top: 1,
        width: 50,
        height: 20,
      );
      const p2 = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 76,
        top: 1,
        width: 50,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(p1, [p1, p2]), 0.5);
    });

    test('纵向 2 个 pane：按高度比例推算', () {
      const top = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 100,
        height: 20,
      );
      const bottom = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 0,
        top: 20,
        width: 100,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(top, [top, bottom]), 0.5);
      expect(PaneResizeMath.estimateRatio(bottom, [top, bottom]), 0.5);
    });

    test('单个 pane：paneWidth == containerWidth，走高宽比例分支', () {
      // 宽度等于容器宽度（非横向分割），因此走高度比例 20/20 = 1.0
      const single = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 100,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(single, [single]), 1.0);
    });

    test('尺寸未知（width=0）返回 null（不除零·E1）', () {
      const p1 = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 0,
        height: 20,
      );
      const p2 = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 50,
        top: 0,
        width: 50,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(p1, [p1, p2]), isNull);
    });

    test('panes 内包含尺寸未知的 pane 时也返回 null', () {
      const p1 = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 50,
        height: 20,
      );
      const p2 = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 50,
        top: 0,
        width: 0,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(p1, [p1, p2]), isNull);
    });

    test('空列表返回 null', () {
      const p1 = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 50,
        height: 20,
      );
      expect(PaneResizeMath.estimateRatio(p1, const []), isNull);
    });
  });

  group('PaneResizeMath.absoluteToDelta', () {
    test('实测值：容器 78、39→43 格（增加 4 格 = 对应 ratio 0.05·notes §A）', () {
      // 39 = round(0.5×78)，43 = round(0.55×78)。差值 4/78 ≈ 0.0513（对应 ratio 0.05）。
      final delta = PaneResizeMath.absoluteToDelta(
        currentCells: 39,
        targetCells: 43,
        containerCells: 78,
      );
      expect(delta, closeTo(4 / 78, 1e-9));
      expect(delta, greaterThan(0));
    });

    test('实测值：缩小（43→39 格）返回负 delta', () {
      final delta = PaneResizeMath.absoluteToDelta(
        currentCells: 43,
        targetCells: 39,
        containerCells: 78,
      );
      expect(delta, closeTo(-4 / 78, 1e-9));
      expect(delta, lessThan(0));
    });

    test('实测值：39→59 格（增加 20 格 = 对应 ratio 0.25）', () {
      final delta = PaneResizeMath.absoluteToDelta(
        currentCells: 39,
        targetCells: 59,
        containerCells: 78,
      );
      expect(delta, closeTo(20 / 78, 1e-9));
    });

    test('delta 上限 0.5（notes §D）：超过 0.5 的请求封顶为 0.5', () {
      // (90-39)/78 = 0.6538 → clamp 0.5
      expect(
        PaneResizeMath.absoluteToDelta(
          currentCells: 39,
          targetCells: 90,
          containerCells: 78,
        ),
        0.5,
      );
      // (0-39)/78 = -0.5（正好在下限）
      expect(
        PaneResizeMath.absoluteToDelta(
          currentCells: 39,
          targetCells: 0,
          containerCells: 78,
        ),
        -0.5,
      );
    });

    test('除零保护：containerCells <= 0 返回 null', () {
      expect(
        PaneResizeMath.absoluteToDelta(
          currentCells: 39,
          targetCells: 43,
          containerCells: 0,
        ),
        isNull,
      );
      expect(
        PaneResizeMath.absoluteToDelta(
          currentCells: 39,
          targetCells: 43,
          containerCells: -10,
        ),
        isNull,
      );
    });
  });

  group('PaneResizeMath.resolveDirection', () {
    // 横向并排 2 个 pane（0 起点，容器尺寸 100x20）。
    const p1 = MultiplexerPane(
      index: 1,
      id: 'w1:p1',
      left: 0,
      top: 0,
      width: 50,
      height: 20,
    );
    const p2 = MultiplexerPane(
      index: 2,
      id: 'w1:p2',
      left: 50,
      top: 0,
      width: 50,
      height: 20,
    );

    test('横向 2 个 pane：左端有右邻取 right，右端取 left', () {
      expect(
        PaneResizeMath.resolveDirection(
          target: p1,
          panes: [p1, p2],
          horizontal: true,
          grow: true,
        ),
        'right',
      );
      expect(
        PaneResizeMath.resolveDirection(
          target: p2,
          panes: [p1, p2],
          horizontal: true,
          grow: true,
        ),
        'left',
      );
    });

    test('纵向 2 个 pane：上方有下邻取 down，下方取 up', () {
      const top = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 100,
        height: 20,
      );
      const bottom = MultiplexerPane(
        index: 2,
        id: 'w1:p2',
        left: 0,
        top: 20,
        width: 100,
        height: 20,
      );
      expect(
        PaneResizeMath.resolveDirection(
          target: top,
          panes: [top, bottom],
          horizontal: false,
          grow: true,
        ),
        'down',
      );
      expect(
        PaneResizeMath.resolveDirection(
          target: bottom,
          panes: [top, bottom],
          horizontal: false,
          grow: true,
        ),
        'up',
      );
    });

    test('3 个 pane 中间：两侧相邻时 grow 优先方向改变', () {
      const p3 = MultiplexerPane(
        index: 3,
        id: 'w1:p3',
        left: 100,
        top: 0,
        width: 50,
        height: 20,
      );
      // grow=true（增大目标）：优先右侧。
      expect(
        PaneResizeMath.resolveDirection(
          target: p2,
          panes: [p1, p2, p3],
          horizontal: true,
          grow: true,
        ),
        'right',
      );
      // grow=false（缩小目标 = 增大相邻）：优先左侧。
      expect(
        PaneResizeMath.resolveDirection(
          target: p2,
          panes: [p1, p2, p3],
          horizontal: true,
          grow: false,
        ),
        'left',
      );
    });

    test('无相邻项（1 个 pane）返回 null', () {
      expect(
        PaneResizeMath.resolveDirection(
          target: p1,
          panes: [p1],
          horizontal: true,
          grow: true,
        ),
        isNull,
      );
    });

    test('尺寸未知（width=0）的 pane 不参与判定（null）', () {
      const unknown = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 0,
        height: 20,
      );
      expect(
        PaneResizeMath.resolveDirection(
          target: unknown,
          panes: [unknown, p2],
          horizontal: true,
          grow: true,
        ),
        isNull,
      );
    });
  });
}
