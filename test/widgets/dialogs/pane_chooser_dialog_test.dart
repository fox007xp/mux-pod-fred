import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import 'package:flutter_muxpod/widgets/dialogs/pane_chooser_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 横向并排 2 个 pane 的 fixture（从 0 开始）
  const p1 = MultiplexerPane(
    index: 1,
    id: 'w1:p1',
    active: true,
    currentPath: '/home/user',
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

  // 非 0 起点 × 多 pane fixture（herdr 实测 x:26 / y:1、E12）
  const nonZeroOriginPanes = [
    MultiplexerPane(
      index: 1,
      id: 'w1:p1',
      left: 26,
      top: 1,
      width: 80,
      height: 24,
    ),
    MultiplexerPane(
      index: 2,
      id: 'w1:p2',
      left: 106,
      top: 1,
      width: 80,
      height: 24,
    ),
  ];

  Future<void> openDialog(
    WidgetTester tester, {
    required List<MultiplexerPane> panes,
    String? initialPaneId,
    String? Function(MultiplexerPane)? labelBuilder,
    required void Function(String paneId) onResize,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                await showDialog<void>(
                  context: context,
                  builder: (_) => PaneChooserDialog(
                    panes: panes,
                    initialPaneId: initialPaneId,
                    labelBuilder: labelBuilder,
                    onResize: onResize,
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
  }

  bool isResizeEnabled(WidgetTester tester) {
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Resize'),
    );
    return button.onPressed != null;
  }

  group('PaneChooserDialog', () {
    testWidgets('初始选择：initialPaneId 在列表内存在时选中该项', (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p2',
        onResize: (_) {},
      );

      expect(find.text('Selected: Pane 2 (80x24)'), findsOneWidget);
      expect(isResizeEnabled(tester), isTrue);
    });

    testWidgets('initialPaneId 不在列表时回退到列表内 active pane', (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p9', // 不存在的 id
        onResize: (_) {},
      );

      expect(find.text('Selected: Pane 1 (80x24)'), findsOneWidget);
      expect(isResizeEnabled(tester), isTrue);
    });

    testWidgets('active pane 也不存在时回退到 panes.first', (tester) async {
      const inactive = [
        MultiplexerPane(
          index: 1,
          id: 'w1:p1',
          left: 0,
          top: 0,
          width: 80,
          height: 24,
        ),
        MultiplexerPane(
          index: 2,
          id: 'w1:p2',
          left: 80,
          top: 0,
          width: 80,
          height: 24,
        ),
      ];
      await openDialog(
        tester,
        panes: inactive,
        initialPaneId: 'w1:p9',
        onResize: (_) {},
      );

      expect(find.text('Selected: Pane 1 (80x24)'), findsOneWidget);
      expect(isResizeEnabled(tester), isTrue);
    });

    testWidgets('点击选择 → 更新 Selected → 点击 Resize 触发 onResize', (tester) async {
      String? resizedId;
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p1',
        onResize: (id) => resizedId = id,
      );

      // 初始已选中 p1
      expect(find.text('Selected: Pane 1 (80x24)'), findsOneWidget);

      // 点击 p2 切换选中项
      await tester.tap(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p2')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected: Pane 2 (80x24)'), findsOneWidget);

      // 点击 Resize 按钮，以当前选中的 paneId 触发 onResize
      await tester.tap(find.widgetWithText(FilledButton, 'Resize'));
      await tester.pumpAndSettle();
      expect(resizedId, 'w1:p2');
    });

    testWidgets('0 起点归一化：非 0 起点 fixture（x:26 / y:1、E12）也能绘制并选择', (
      tester,
    ) async {
      String? resizedId;
      await openDialog(
        tester,
        panes: nonZeroOriginPanes,
        initialPaneId: 'w1:p1',
        onResize: (id) => resizedId = id,
      );

      // 两个 tile 都能被找到（绘制在屏幕内）且可点击选择
      expect(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p2')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p2')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected: Pane 2 (80x24)'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Resize'));
      await tester.pumpAndSettle();
      expect(resizedId, 'w1:p2');
    });

    testWidgets("空列表：不显示网格与 'Tap a pane to select'，Resize 禁用", (tester) async {
      await openDialog(tester, panes: const [], onResize: (_) {});

      // 不存在网格 tile（网格隐藏）
      expect(
        find.byKey(const ValueKey('terminal-resize-pane-w1:p1')),
        findsNothing,
      );
      // 空列表时也不显示未选择提示
      expect(find.text('Tap a pane to select'), findsNothing);
      // Resize disabled
      expect(isResizeEnabled(tester), isFalse);
      // Cancel 保持可用
      final cancel = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Cancel'),
      );
      expect(cancel.onPressed, isNotNull);
    });

    testWidgets('标签注入：labelBuilder（显示 cwd）反映到 Selected 中', (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p1',
        labelBuilder: (pane) => pane.currentPath,
        onResize: (_) {},
      );

      // cwd 作为标签显示（而不是 'Pane N'）
      expect(find.text('Selected: /home/user (80x24)'), findsOneWidget);
      expect(find.text('Selected: Pane 1 (80x24)'), findsNothing);
    });

    testWidgets("标签注入：labelBuilder 返回 null 时回退为 'Pane N'", (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p2',
        labelBuilder: (pane) => null,
        onResize: (_) {},
      );

      expect(find.text('Selected: Pane 2 (80x24)'), findsOneWidget);
    });

    testWidgets("标签注入：未指定 labelBuilder 时显示 'Pane N'（按索引）", (tester) async {
      await openDialog(
        tester,
        panes: [p1, p2],
        initialPaneId: 'w1:p1',
        onResize: (_) {},
      );

      expect(find.text('Selected: Pane 1 (80x24)'), findsOneWidget);
    });

    testWidgets('网格内按 索引 + WxH 格式显示', (tester) async {
      await openDialog(tester, panes: [p1, p2], onResize: (_) {});

      expect(find.text('1\n80x24'), findsOneWidget);
      expect(find.text('2\n80x24'), findsOneWidget);
    });

    testWidgets('尺寸未知的 pane（width=0 / height=0）显示未知尺寸文案', (tester) async {
      // 将尺寸未知的 pane 放在最前（left:0 / top:0），使网格的 clamp 计算
      //（最小尺寸 20x14）不会因越界位置出错
      const unknownSize = MultiplexerPane(
        index: 3,
        id: 'w1:p3',
        left: 0,
        top: 0,
        width: 0,
        height: 0,
      );
      await openDialog(
        tester,
        panes: [unknownSize, p1, p2],
        initialPaneId: 'w1:p3',
        onResize: (_) {},
      );

      // 网格内显示 索引 + 未知尺寸
      expect(find.text('3\nUnknown size'), findsOneWidget);
      // Selected 行同样回退显示
      expect(find.text('Selected: Pane 3 (Unknown size)'), findsOneWidget);
      // 即使尺寸未知也可选择和点击 Resize
      expect(isResizeEnabled(tester), isTrue);
    });
  });
}
