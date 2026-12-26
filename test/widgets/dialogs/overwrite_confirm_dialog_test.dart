import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/sftp/overwrite_choice.dart';
import 'package:flutter_muxpod/widgets/dialogs/overwrite_confirm_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

/// 覆盖确认对话框的通用 widget 测试。
///
/// 验证对象（实现计划 §L2-1-c DoD / T1）:
/// - batch 模式: 显示 覆盖 / 重命名 / 跳过 + applyToAll 勾选框
/// - single 模式: 显示 覆盖 / 重命名 / 取消
/// - 结果值（choice / applyToAll）的验证
/// - barrier dismiss = null（操作中断）
///
/// 按钮文案从 l10n getter（AppLocalizations.fileSkipAction 等）
/// 获取后查找（以便跟随 l10n 文案变化、不直接写死文案）。
void main() {
  // 显示对话框并返回其 l10n
  Future<AppLocalizations> pumpDialog(
    WidgetTester tester, {
    OverwriteDialogMode mode = OverwriteDialogMode.single,
    bool showApplyToAll = false,
    String fileName = 'report.pdf',
    void Function(OverwriteConfirmResult? result)? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                final result = await showOverwriteConfirmDialog(
                  context,
                  fileName: fileName,
                  mode: mode,
                  showApplyToAll: showApplyToAll,
                );
                onResult?.call(result);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(AlertDialog));
    return AppLocalizations.of(ctx);
  }

  group('batch 模式（#40 用）', () {
    testWidgets('覆盖/重命名/跳过 3 个按钮与 applyToAll 显示', (tester) async {
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.batch,
        showApplyToAll: true,
      );

      expect(find.text('report.pdf'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsOneWidget);
      expect(
        find.widgetWithText(TextButton, l10n.fileSkipAction),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, l10n.fileRenameAction),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, l10n.fileOverwriteAction),
        findsOneWidget,
      );
    });

    testWidgets('选择 skip 时返回 choice=skip', (tester) async {
      OverwriteConfirmResult? result;
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.batch,
        showApplyToAll: true,
        onResult: (r) => result = r,
      );

      await tester.tap(find.widgetWithText(TextButton, l10n.fileSkipAction));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, OverwriteChoice.skip);
      expect(result!.applyToAll, isFalse);
    });

    testWidgets('选择 skip 并勾选 applyToAll 时 choice=skip、applyToAll=true', (
      tester,
    ) async {
      OverwriteConfirmResult? result;
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.batch,
        showApplyToAll: true,
        onResult: (r) => result = r,
      );

      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, l10n.fileSkipAction));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, OverwriteChoice.skip);
      expect(result!.applyToAll, isTrue);
    });

    testWidgets('选择 rename 时 choice=rename', (tester) async {
      OverwriteConfirmResult? result;
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.batch,
        onResult: (r) => result = r,
      );

      await tester.tap(find.widgetWithText(TextButton, l10n.fileRenameAction));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, OverwriteChoice.rename);
    });
  });

  group('single 模式（#41 用）', () {
    testWidgets('显示 覆盖/重命名/取消、不显示 applyToAll', (tester) async {
      final l10n = await pumpDialog(tester, mode: OverwriteDialogMode.single);

      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        find.widgetWithText(TextButton, l10n.commonCancel),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextButton, l10n.fileRenameAction),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, l10n.fileOverwriteAction),
        findsOneWidget,
      );
    });

    testWidgets('选择 cancel 时 choice=cancel', (tester) async {
      OverwriteConfirmResult? result;
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.single,
        onResult: (r) => result = r,
      );

      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, OverwriteChoice.cancel);
    });

    testWidgets('选择 rename 时 choice=rename', (tester) async {
      OverwriteConfirmResult? result;
      final l10n = await pumpDialog(
        tester,
        mode: OverwriteDialogMode.single,
        onResult: (r) => result = r,
      );

      await tester.tap(find.widgetWithText(TextButton, l10n.fileRenameAction));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, OverwriteChoice.rename);
    });

    testWidgets('barrier dismiss 时为 null（操作中断）', (tester) async {
      OverwriteConfirmResult? result;
      await pumpDialog(
        tester,
        mode: OverwriteDialogMode.single,
        onResult: (r) => result = r,
      );

      // 点击 barrier（对话框外、屏幕左上角）触发 dismiss
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(result, isNull);
    });
  });
}
