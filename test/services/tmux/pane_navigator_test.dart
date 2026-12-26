import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/tmux/pane_navigator.dart';
import 'package:flutter_muxpod/services/tmux/tmux_models.dart';

void main() {
  group('PaneNavigator', () {
    group('findAdjacentPane', () {
      test('水平 2 分割下的 left/right 导航', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 40,
            height: 24,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 41,
            top: 0,
            width: 39,
            height: 24,
          ),
        ];

        // 从 pane0 向右 → pane1
        final right = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[0],
          direction: SwipeDirection.right,
        );
        expect(right?.id, '%1');

        // 从 pane1 向左 → pane0
        final left = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[1],
          direction: SwipeDirection.left,
        );
        expect(left?.id, '%0');

        // 从 pane0 向左 → null（边缘）
        final noLeft = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[0],
          direction: SwipeDirection.left,
        );
        expect(noLeft, isNull);

        // 从 pane1 向右 → null（边缘）
        final noRight = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[1],
          direction: SwipeDirection.right,
        );
        expect(noRight, isNull);
      });

      test('垂直 2 分割下的 up/down 导航', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 80,
            height: 12,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 0,
            top: 13,
            width: 80,
            height: 11,
          ),
        ];

        // 从 pane0 向下 → pane1
        final down = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[0],
          direction: SwipeDirection.down,
        );
        expect(down?.id, '%1');

        // 从 pane1 向上 → pane0
        final up = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[1],
          direction: SwipeDirection.up,
        );
        expect(up?.id, '%0');

        // 从 pane0 向上 → null
        expect(
          PaneNavigator.findAdjacentPane(
            panes: panes,
            current: panes[0],
            direction: SwipeDirection.up,
          ),
          isNull,
        );
      });

      test('垂直 3 分割时返回最近的 pane', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 80,
            height: 12,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 0,
            top: 13,
            width: 80,
            height: 12,
          ),
          const TmuxPane(
            index: 2,
            id: '%2',
            left: 0,
            top: 26,
            width: 80,
            height: 11,
          ),
        ];

        // 从 pane0 向下 → pane1（不是 pane2，而是最近的 pane1）
        final down = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[0],
          direction: SwipeDirection.down,
        );
        expect(down?.id, '%1');

        // 从 pane2 向上 → pane1
        final up = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[2],
          direction: SwipeDirection.up,
        );
        expect(up?.id, '%1');
      });

      test('T 字布局下重叠条件生效', () {
        // 上: 1 个宽 pane
        // 下: 左右 2 个 pane
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 80,
            height: 12,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 0,
            top: 13,
            width: 40,
            height: 11,
          ),
          const TmuxPane(
            index: 2,
            id: '%2',
            left: 41,
            top: 13,
            width: 39,
            height: 11,
          ),
        ];

        // 从 pane0 向下: pane1 或 pane2（两者都有重叠，返回最近的）
        final down = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[0],
          direction: SwipeDirection.down,
        );
        expect(down, isNotNull);
        expect(['%1', '%2'], contains(down?.id));

        // 从 pane1 向上 → pane0（有重叠）
        final up = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[1],
          direction: SwipeDirection.up,
        );
        expect(up?.id, '%0');

        // 从 pane1 向右 → pane2
        final right = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[1],
          direction: SwipeDirection.right,
        );
        expect(right?.id, '%2');
      });

      test('L 字布局下无重叠的方向返回 null', () {
        // 左上: pane0
        // 右上: pane1
        // 左下: pane2（右下没有 pane）
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 40,
            height: 12,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 41,
            top: 0,
            width: 39,
            height: 24,
          ),
          const TmuxPane(
            index: 2,
            id: '%2',
            left: 0,
            top: 13,
            width: 40,
            height: 11,
          ),
        ];

        // 从 pane2 向右 → pane1（垂直方向有重叠）
        final right = PaneNavigator.findAdjacentPane(
          panes: panes,
          current: panes[2],
          direction: SwipeDirection.right,
        );
        expect(right?.id, '%1');
      });

      test('只有 1 个 pane 时所有方向均为 null', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 80,
            height: 24,
          ),
        ];

        for (final direction in SwipeDirection.values) {
          expect(
            PaneNavigator.findAdjacentPane(
              panes: panes,
              current: panes[0],
              direction: direction,
            ),
            isNull,
          );
        }
      });

      test('pane 列表为空时返回 null', () {
        const current = TmuxPane(
          index: 0,
          id: '%0',
          left: 0,
          top: 0,
          width: 80,
          height: 24,
        );
        for (final direction in SwipeDirection.values) {
          expect(
            PaneNavigator.findAdjacentPane(
              panes: const [],
              current: current,
              direction: direction,
            ),
            isNull,
          );
        }
      });
    });

    group('getNavigableDirections', () {
      test('水平 2 分割时返回正确的方向映射', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 40,
            height: 24,
          ),
          const TmuxPane(
            index: 1,
            id: '%1',
            left: 41,
            top: 0,
            width: 39,
            height: 24,
          ),
        ];

        final dirs = PaneNavigator.getNavigableDirections(
          panes: panes,
          current: panes[0],
        );

        expect(dirs[SwipeDirection.right], isTrue);
        expect(dirs[SwipeDirection.left], isFalse);
        expect(dirs[SwipeDirection.up], isFalse);
        expect(dirs[SwipeDirection.down], isFalse);
      });

      test('只有 1 个 pane 时所有方向为 false', () {
        final panes = [
          const TmuxPane(
            index: 0,
            id: '%0',
            left: 0,
            top: 0,
            width: 80,
            height: 24,
          ),
        ];

        final dirs = PaneNavigator.getNavigableDirections(
          panes: panes,
          current: panes[0],
        );

        for (final dir in SwipeDirection.values) {
          expect(dirs[dir], isFalse);
        }
      });
    });

    group('detectSwipeDirection', () {
      test('检测向右的滑动', () {
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(60, 10)),
          SwipeDirection.right,
        );
      });

      test('检测向左的滑动', () {
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(-60, -10)),
          SwipeDirection.left,
        );
      });

      test('检测向下的滑动', () {
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(10, 60)),
          SwipeDirection.down,
        );
      });

      test('检测向上的滑动', () {
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(-10, -60)),
          SwipeDirection.up,
        );
      });

      test('移动距离低于阈值时返回 null', () {
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(30, 10)),
          isNull,
        );
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(10, 30)),
          isNull,
        );
        expect(PaneNavigator.detectSwipeDirection(Offset.zero), isNull);
      });

      test('使用自定义阈值检测', () {
        // 默认阈值(50)下检测不到，但阈值为 20 时可以检测到
        expect(PaneNavigator.detectSwipeDirection(const Offset(30, 5)), isNull);
        expect(
          PaneNavigator.detectSwipeDirection(
            const Offset(30, 5),
            threshold: 20,
          ),
          SwipeDirection.right,
        );
      });

      test('dx == dy 时优先垂直方向', () {
        // abs(dx) == abs(dy) 时进入 dy 侧的 else 分支
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(60, 60)),
          SwipeDirection.down,
        );
        expect(
          PaneNavigator.detectSwipeDirection(const Offset(-60, -60)),
          SwipeDirection.up,
        );
      });
    });

    group('SwipeDirectionExtension.inverted', () {
      test('up 的反向是 down', () {
        expect(SwipeDirection.up.inverted, SwipeDirection.down);
      });

      test('down 的反向是 up', () {
        expect(SwipeDirection.down.inverted, SwipeDirection.up);
      });

      test('left 的反向是 right', () {
        expect(SwipeDirection.left.inverted, SwipeDirection.right);
      });

      test('right 的反向是 left', () {
        expect(SwipeDirection.right.inverted, SwipeDirection.left);
      });

      test('两次反转后恢复原值', () {
        for (final dir in SwipeDirection.values) {
          expect(dir.inverted.inverted, dir);
        }
      });
    });
  });
}
