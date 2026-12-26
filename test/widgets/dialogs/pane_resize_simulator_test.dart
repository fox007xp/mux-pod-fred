import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import 'package:flutter_muxpod/widgets/dialogs/resize/pane_resize_simulator.dart';
import 'package:flutter_test/flutter_test.dart';

// simulatePaneResizeAbsolute（tmux resize-pane 简易模拟、纯函数）的
// 单元测试。算法是从 resize_dialog.dart 的旧 _simulatePaneResizeAbsolute
// 1:1 迁移而来（禁止改动），因此期望值是按规格（Step1-4、identity 3 条件、
// clamp 边界）直接计算得出。

MultiplexerPane paneOf(List<MultiplexerPane> panes, String id) =>
    panes.firstWhere((p) => p.id == id);

void main() {
  // 横向并排 2 pane fixture（0 起点、容器 160x24）。
  const p1 = MultiplexerPane(
    index: 1,
    id: 'p1',
    left: 0,
    top: 0,
    width: 80,
    height: 24,
  );
  const p2 = MultiplexerPane(
    index: 2,
    id: 'p2',
    left: 80,
    top: 0,
    width: 80,
    height: 24,
  );

  group('simulatePaneResizeAbsolute', () {
    test('横向并排 2 pane: 修改 target 宽度，左邻宽度缩为 winW-hSep-colWidth', () {
      // 间隙 4 的横向并排（前提是 hSep=4、左邻判定要求间隙 >= 1）。
      const gapP1 = MultiplexerPane(
        index: 1,
        id: 'gapP1',
        left: 0,
        top: 0,
        width: 80,
        height: 24,
      );
      const gapP2 = MultiplexerPane(
        index: 2,
        id: 'gapP2',
        left: 84,
        top: 0,
        width: 76,
        height: 24,
      );

      final result = simulatePaneResizeAbsolute(
        panes: const [gapP1, gapP2],
        targetId: 'gapP2',
        newCols: 100,
        newRows: 24,
      );

      expect(result.length, 2);
      // hSep = 84 - (0 + 80) = 4。winW = 160。
      // 左邻（gapP1）: 只改宽度（winW - hSep - colWidth = 160 - 4 - 100 = 56）。
      expect(paneOf(result, 'gapP1').left, 0);
      expect(paneOf(result, 'gapP1').top, 0);
      expect(paneOf(result, 'gapP1').width, 56);
      expect(paneOf(result, 'gapP1').height, 24);
      // target（gapP2）: left = leftNeighbors.first.left + leftWidth + hSep
      // = 0 + 56 + 4 = 60。
      expect(paneOf(result, 'gapP2').left, 60);
      expect(paneOf(result, 'gapP2').top, 0);
      expect(paneOf(result, 'gapP2').width, 100);
      expect(paneOf(result, 'gapP2').height, 24);
    });

    test('纵向并排 2 pane: 分配高度，余量由最后一个其他窗格吸收', () {
      const v1 = MultiplexerPane(
        index: 1,
        id: 'v1',
        left: 0,
        top: 0,
        width: 80,
        height: 12,
      );
      const v2 = MultiplexerPane(
        index: 2,
        id: 'v2',
        left: 0,
        top: 12,
        width: 80,
        height: 12,
      );

      final result = simulatePaneResizeAbsolute(
        panes: const [v1, v2],
        targetId: 'v2',
        newCols: 80,
        newRows: 20,
      );

      // vSep = 12 - 12 = 0。availableH = 24、maxTargetH = 23 → targetH = 20。
      // remainingH = 4 → 全部由 v1（最后一个其他窗格）吸收。
      expect(paneOf(result, 'v1').top, 0);
      expect(paneOf(result, 'v1').height, 4);
      expect(paneOf(result, 'v2').top, 4);
      expect(paneOf(result, 'v2').height, 20);
    });

    test('纵向并排 3 pane: 按比例分配 + 余数由最后一个其他窗格吸收', () {
      const a = MultiplexerPane(
        index: 1,
        id: 'a',
        left: 0,
        top: 0,
        width: 80,
        height: 8,
      );
      const b = MultiplexerPane(
        index: 2,
        id: 'b',
        left: 0,
        top: 8,
        width: 80,
        height: 8,
      );
      const c = MultiplexerPane(
        index: 3,
        id: 'c',
        left: 0,
        top: 16,
        width: 80,
        height: 8,
      );

      final result = simulatePaneResizeAbsolute(
        panes: const [a, b, c],
        targetId: 'c',
        newCols: 80,
        newRows: 13,
      );

      // availableH = 24、otherCount = 2、maxTargetH = 22 → targetH = 13。
      // remainingH = 11、otherSum = 16:
      //   a = round(11 * 8 / 16) = round(5.5) = 6（按比例分配）
      //   b = 11 - 6 = 5（最后一个吸收余量）
      // tops: a→0、b→6、c→11。
      expect(paneOf(result, 'a').top, 0);
      expect(paneOf(result, 'a').height, 6);
      expect(paneOf(result, 'b').top, 6);
      expect(paneOf(result, 'b').height, 5);
      expect(paneOf(result, 'c').top, 11);
      expect(paneOf(result, 'c').height, 13);
    });

    test('无左邻（target 在最左）: 位置不变、右邻不变', () {
      final result = simulatePaneResizeAbsolute(
        panes: const [p1, p2],
        targetId: 'p1',
        newCols: 100,
        newRows: 24,
      );

      // colWidth = 100.clamp(1, 160) = 100。无左邻 → newColLeft = 0。
      expect(paneOf(result, 'p1').left, 0);
      expect(paneOf(result, 'p1').top, 0);
      expect(paneOf(result, 'p1').width, 100);
      expect(paneOf(result, 'p1').height, 24);
      // 列外（右邻）无变化。
      expect(paneOf(result, 'p2').left, 80);
      expect(paneOf(result, 'p2').width, 80);
      expect(paneOf(result, 'p2').height, 24);
    });

    test('identity: panes 为空时原样返回输入列表', () {
      const input = <MultiplexerPane>[];
      final result = simulatePaneResizeAbsolute(
        panes: input,
        targetId: 'p1',
        newCols: 100,
        newRows: 24,
      );

      expect(identical(result, input), isTrue);
      expect(result, isEmpty);
    });

    test('identity: 目标 ID 不存在时原样返回输入列表', () {
      const input = [p1, p2];
      final result = simulatePaneResizeAbsolute(
        panes: input,
        targetId: 'missing',
        newCols: 100,
        newRows: 24,
      );

      expect(identical(result, input), isTrue);
    });

    test('identity: winW == 0 时原样返回输入列表', () {
      // target 存在但所有 pane 的 width 为 0 → winW == 0。
      const z = MultiplexerPane(index: 1, id: 'z', left: 0, top: 0);
      const input = [z];
      final result = simulatePaneResizeAbsolute(
        panes: input,
        targetId: 'z',
        newCols: 100,
        newRows: 24,
      );

      expect(identical(result, input), isTrue);
    });

    test('clamp: newCols/newRows = 0 时被钳制到最小 1', () {
      // 间隙 4 的横向并排（有左邻、hSep = 4）。
      const gapP1 = MultiplexerPane(
        index: 1,
        id: 'gapP1',
        left: 0,
        top: 0,
        width: 80,
        height: 24,
      );
      const gapP2 = MultiplexerPane(
        index: 2,
        id: 'gapP2',
        left: 84,
        top: 0,
        width: 76,
        height: 24,
      );

      final result = simulatePaneResizeAbsolute(
        panes: const [gapP1, gapP2],
        targetId: 'gapP2',
        newCols: 0,
        newRows: 0,
      );

      // colWidth = 0.clamp(1, winW - hSep - 1 = 155) = 1。
      // leftWidth = max(1, 160 - 4 - 1) = 155。
      expect(paneOf(result, 'gapP1').width, 155);
      // newColLeft = 0 + 155 + 4 = 159。
      expect(paneOf(result, 'gapP2').left, 159);
      expect(paneOf(result, 'gapP2').width, 1);
      // targetH = 0.clamp(1, 24) = 1。
      expect(paneOf(result, 'gapP2').height, 1);
    });

    test('clamp: newCols/newRows 超过上限时被钳制到 winW/availableH', () {
      // 间隙 4 的横向并排（有左邻、hSep = 4）。
      const gapP1 = MultiplexerPane(
        index: 1,
        id: 'gapP1',
        left: 0,
        top: 0,
        width: 80,
        height: 24,
      );
      const gapP2 = MultiplexerPane(
        index: 2,
        id: 'gapP2',
        left: 84,
        top: 0,
        width: 76,
        height: 24,
      );

      final result = simulatePaneResizeAbsolute(
        panes: const [gapP1, gapP2],
        targetId: 'gapP2',
        newCols: 500,
        newRows: 100,
      );

      // colWidth = 500.clamp(1, 155) = 155。leftWidth = max(1, 160 - 4 - 155) = 1。
      expect(paneOf(result, 'gapP1').width, 1);
      // newColLeft = 0 + 1 + 4 = 5。
      expect(paneOf(result, 'gapP2').left, 5);
      expect(paneOf(result, 'gapP2').width, 155);
      // targetH = 100.clamp(1, 24) = 24。
      expect(paneOf(result, 'gapP2').height, 24);
    });
  });
}
