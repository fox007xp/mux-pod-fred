import 'package:flutter_test/flutter_test.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('任务①：herdr 整个终端尺寸调整（Select Session 入口）', () {
    testWidgets('在会话选择器中 Resize 修改 PTY 尺寸成功后，会通过隐藏 TUI 完成同步', (tester) async {
      final client = await pumpHerdrAndOpenWorkspaceSelector(
        tester,
        clientFactory: () => StartPtyResizeClient(),
        execOutputs: {
          // 队列数据耗尽后的兜底逻辑（确认收敛时的重新轮询与同步）也
          // 返回 94x39（实测换算公式 cols-26 / rows-1 的期望值）。
          'herdr api snapshot': kHerdrResizedSnapshotFixture,
        },
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotWithLayoutFixture, // 连接时：area 80x24
            kHerdrSnapshotWithLayoutFixture, // 弹窗初始值（currentPtySize）
            kHerdrSnapshotWithLayoutFixture, // ensureStarted 使用的当前 PTY 尺寸
            kHerdrResizedSnapshotFixture, // 収束確認: area 94x39（= 120-26 / 40-1）
            kHerdrResizedSnapshotFixture, // _syncAfterHerdrMutation
          ],
        },
      );

      await tester.tap(find.byTooltip('Resize Terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));

      // 选择预设尺寸 → 点击 Resize 确认（经隐藏 TUI 桥接执行）。
      await tester.tap(find.text('120x40 (Wide)'));
      await tester.pump();
      await tester.tap(find.text('Resize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // 成功时不弹出 fail-closed 提示条。
      expect(
        find.textContaining(
          'Resize failed. The terminal size could not be applied.',
        ),
        findsNothing,
        reason: '尺寸收敛确认成功时不应弹出 fail-closed 提示',
      );
      // 隐藏 TUI 的托管 PTY 被惰性启动，并已发送 120x40 尺寸变更。
      final managed = (client as StartPtyResizeClient).managedProcesses;
      expect(managed, isNotEmpty, reason: '隐藏 TUI 已通过惰性启动方式拉起');
      expect(
        managed.last.resizes,
        contains((120, 40)),
        reason: '请求的 120x40 尺寸通过托管 PTY 的 window-change 发出',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('在会话选择器中点击 Resize 会尝试修改 PTY 请求尺寸'
        '（走隐藏 TUI 桥接，失败时给 fail-closed 提示）', (tester) async {
      await pumpHerdrAndOpenWorkspaceSelector(tester);

      // 整个终端尺寸调整不依赖窗格数量，只要具备 resize 能力
      // 该入口就会始终显示。
      expect(find.byTooltip('Resize Terminal'), findsOneWidget);

      await tester.tap(find.byTooltip('Resize Terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));

      // 与 tmux 的 ResizeWindowDialog 结构一致（尺寸输入行 + 预设尺寸
      // + Cancel/Resize 按钮，省略网格预览）并附带 PTY 目标尺寸说明。
      expect(find.text('Resize Terminal'), findsOneWidget);
      expect(
        find.textContaining('Changes the size of the whole terminal'),
        findsOneWidget,
        reason: '用户选定方案 4：调整整个终端（PTY）尺寸，对所有工作区生效（英文文案）',
      );
      expect(find.text('Cols'), findsOneWidget);
      expect(find.text('Rows'), findsOneWidget);
      expect(find.text('80x24 (Standard)'), findsOneWidget);
      expect(find.text('120x40 (Wide)'), findsOneWidget);

      // 选择预设尺寸 → 点击 Resize 确认（经隐藏 TUI 桥接执行）。
      await tester.tap(find.text('120x40 (Wide)'));
      await tester.pump();
      await tester.tap(find.text('Resize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // FakeSshClient 无法启动隐藏 TUI（托管 PTY），因此
      // HerdrResizeBridge 启动失败后会显示 fail-closed 提示条。
      expect(
        find.textContaining(
          'Resize failed. The terminal size could not be applied.',
        ),
        findsOneWidget,
        reason: '尺寸未生效（其它客户端抢占或显示设置不一致）时给 fail-closed 提示',
      );

      // 推进时间直到 SnackBar 自动关闭（4 秒），消化所有待执行的定时器。
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 750));
    });

    testWidgets('取消 Resize Terminal 对话框不会尝试执行 resize', (tester) async {
      await pumpHerdrAndOpenWorkspaceSelector(tester);

      await tester.tap(find.byTooltip('Resize Terminal'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Resize Terminal'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 取消时既不启动隐藏 TUI 也不调整尺寸（无提示条）。
      expect(
        find.textContaining(
          'Resize failed. The terminal size could not be applied.',
        ),
        findsNothing,
        reason: '取消不会启动桥接器（mounted 守卫）',
      );

      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
