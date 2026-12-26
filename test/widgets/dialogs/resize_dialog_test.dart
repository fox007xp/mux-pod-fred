import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import 'package:flutter_muxpod/services/terminal/font_calculator.dart';
import 'package:flutter_muxpod/widgets/dialogs/resize_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

// C4: HerdrResizePaneDialog（与 tmux 同结构的绝对值 UI）的 widget 测试。
//
// 新布局（用户决定、正式版）:
//   Preview（估算标签）→ 警告（仅 pane 2 个以上）→ Cols/Rows 数值输入 →
//   绝对值预设（80x24 (Standard) 等）→ Cancel / Resize
// 返回值: ResizeResult(cols, rows)

// 让测试能拿到 showDialog 返回值的 harness。
class _DialogHarness {
  ResizeResult? result;
}

void main() {
  // 横排 2 个 pane 的 fixture（0 起点、容器 160x24）。
  const p1 = MultiplexerPane(
    index: 1,
    id: 'w1:p1',
    active: true,
    left: 0,
    top: 0,
    width: 80,
    height: 24,
  );
  const p2 = MultiplexerPane(
    index: 2,
    id: 'w1:p2',
    left: 80,
    top: 0,
    width: 80,
    height: 24,
  );

  // 让测试能拿到 showDialog 返回值的 harness。
  Future<_DialogHarness> openDialog(
    WidgetTester tester, {
    List<MultiplexerPane> panes = const [],
    int currentCols = 80,
    int currentRows = 24,
    double screenWidth = 0,
    double screenHeight = 0,
    double fontSize = 14,
    String fontFamily = 'monospace',
  }) async {
    // 为避免对话框底部（预设 chip 等）超出默认的 800x600 画布
    // 导致点击落空，纵向留足空间。
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final harness = _DialogHarness();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                harness.result = await showDialog<ResizeResult>(
                  context: context,
                  builder: (_) => HerdrResizePaneDialog(
                    targetPaneId: 'w1:p1',
                    panes: panes,
                    currentCols: currentCols,
                    currentRows: currentRows,
                    screenWidth: screenWidth,
                    screenHeight: screenHeight,
                    fontSize: fontSize,
                    fontFamily: fontFamily,
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return harness;
  }

  Future<void> tapResize(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Resize'));
    await tester.pumpAndSettle();
  }

  group('HerdrResizePaneDialog', () {
    testWidgets('警告: 只有 1 个 pane 时不显示（条件4）', (tester) async {
      await openDialog(tester, panes: [p1]);

      expect(find.text('Other pane sizes may also change.'), findsNothing);
    });

    testWidgets('警告: pane 2 个以上时显示（条件4）', (tester) async {
      await openDialog(tester, panes: [p1, p2]);

      expect(find.text('Other pane sizes may also change.'), findsOneWidget);
    });

    testWidgets('布局: 预览（估算）、Cols/Rows 输入、绝对值预设', (tester) async {
      await openDialog(tester, panes: [p1, p2]);

      // 预览（估算标签、0 起点归一化）。
      expect(find.text('Estimated'), findsOneWidget);
      expect(find.text('1\n80x24'), findsOneWidget);
      expect(find.text('2\n80x24'), findsOneWidget);
      // Cols/Rows 数值输入。
      expect(find.text('Cols'), findsOneWidget);
      expect(find.text('Rows'), findsOneWidget);
      // 绝对值预设（与 tmux 共用）。
      expect(find.text('80x24 (Standard)'), findsOneWidget);
      expect(find.text('120x40 (Wide)'), findsOneWidget);
      expect(find.text('160x50 (Full HD)'), findsOneWidget);
      // 旧 UI 元素已删除（用户决定）: Current 显示、方向键盘、相对量 chip。
      expect(find.text('Current: 80 x 24'), findsNothing);
      expect(find.byTooltip('Right'), findsNothing);
      expect(find.text('+20%'), findsNothing);
      expect(find.text('Direction'), findsNothing);
    });

    testWidgets('用 Cols/Rows 的 ◀▶ 步进器改变数值', (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        currentCols: 100,
        currentRows: 70,
      );

      // 初始值（currentCols / currentRows）。
      expect(find.text('100'), findsOneWidget);
      expect(find.text('70'), findsOneWidget);

      // Cols ▶ 1 次 → 101（.first = Cols 的 ▶）。
      await tester.tap(find.byIcon(Icons.chevron_right).first);
      await tester.pump();
      expect(find.text('101'), findsOneWidget);

      // Rows ◀ 1 次 → 69（.last = Rows 的 ◀）。
      await tester.tap(find.byIcon(Icons.chevron_left).last);
      await tester.pump();
      expect(find.text('69'), findsOneWidget);
    });

    testWidgets('选择预设会更新 Cols/Rows 并反映到 Resize', (tester) async {
      final harness = await openDialog(
        tester,
        panes: [p1, p2],
        currentCols: 100,
        currentRows: 70,
      );

      await tester.tap(find.text('80x24 (Standard)'));
      await tester.pump();
      expect(find.text('80'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);

      await tapResize(tester);

      expect(harness.result, isNotNull);
      expect(harness.result!.cols, 80);
      expect(harness.result!.rows, 24);
      expect(find.text('Resize Pane'), findsNothing);
    });

    testWidgets('Resize 返回 ResizeResult(cols, rows)（保持初始值）', (tester) async {
      final harness = await openDialog(
        tester,
        panes: [p1, p2],
        currentCols: 100,
        currentRows: 70,
      );

      await tapResize(tester);

      expect(harness.result, isNotNull);
      expect(harness.result!.cols, 100);
      expect(harness.result!.rows, 70);
    });

    testWidgets('尺寸未知的 pane（width=0）在预览里显示「尺寸未知」（E1）', (tester) async {
      const unknown = MultiplexerPane(
        index: 1,
        id: 'w1:p1',
        left: 0,
        top: 0,
        width: 0,
        height: 0,
      );
      await openDialog(tester, panes: [unknown]);

      expect(find.text('1\nUnknown size'), findsOneWidget);
      expect(find.text('Estimated'), findsOneWidget);
    });

    testWidgets('Match Screen 预设会显示且可选择', (tester) async {
      final matchCols = FontCalculator.calculateMaxCols(
        screenWidth: 800,
        fontSize: 14,
        fontFamily: 'monospace',
      );
      final matchRows = FontCalculator.calculateMaxRows(
        screenHeight: 1400,
        fontSize: 14,
        fontFamily: 'monospace',
      );
      final harness = await openDialog(
        tester,
        panes: [p1],
        screenWidth: 800,
        screenHeight: 1400,
        fontSize: 14,
        fontFamily: 'monospace',
      );

      expect(
        find.text('Match Screen ($matchCols x $matchRows)'),
        findsOneWidget,
      );

      await tester.tap(find.text('Match Screen ($matchCols x $matchRows)'));
      await tester.pump();
      await tapResize(tester);

      expect(harness.result, isNotNull);
      expect(harness.result!.cols, matchCols);
      expect(harness.result!.rows, matchRows);
    });

    testWidgets('panes 为空: 无预览、无警告，只有 Cols/Rows 输入', (tester) async {
      await openDialog(tester, panes: const []);

      expect(find.text('Estimated'), findsNothing);
      expect(find.text('Other pane sizes may also change.'), findsNothing);
      expect(find.text('Cols'), findsOneWidget);
      expect(find.text('Rows'), findsOneWidget);
      expect(find.text('80x24 (Standard)'), findsOneWidget);
    });

    testWidgets('Cancel 返回 null 并关闭', (tester) async {
      final harness = await openDialog(tester, panes: [p1, p2]);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(harness.result, isNull);
      expect(find.text('Resize Pane'), findsNothing);
    });
  });
}
