import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/settings/pickers/text_input_dialog.dart';

/// 数字输入对话框（showNumberInputDialog）的校验（审计项 19）。
void main() {
  /// 对话框里的输入框。
  final dialogField = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  /// 对话框里的保存按钮。
  final saveButton = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Save'),
  );

  /// 对话框里的取消按钮。
  final cancelButton = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text('Cancel'),
  );

  /// 打开数字输入对话框，范围不传则不校验范围。返回 onSave 收到的值。
  Future<List<int>> openDialog(
    WidgetTester tester, {
    int? min,
    int? max,
  }) async {
    final saved = <int>[];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: TextButton(
                onPressed: () => showNumberInputDialog(
                  context,
                  ref,
                  title: 'Number',
                  currentValue: 4,
                  min: min,
                  max: max,
                  onSave: saved.add,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return saved;
  }

  /// 在输入框里填入 [text] 并点保存。
  Future<void> save(WidgetTester tester, String text) async {
    await tester.enterText(dialogField, text);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
  }

  testWidgets('non-integer input keeps the dialog open and shows an error', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, 'abc');

    expect(saved, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Please enter an integer'), findsOneWidget);
  });

  testWidgets('empty input keeps the dialog open and shows an error', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '');

    expect(saved, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Please enter an integer'), findsOneWidget);
  });

  testWidgets('out-of-range input saves the clamped value and stays open', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '99');

    expect(saved, [8]);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<TextField>(dialogField).controller!.text, '8');
    expect(find.text('Allowed range is 1 to 8. Saved as 8.'), findsOneWidget);

    await save(tester, '0');

    expect(saved, [8, 1]);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<TextField>(dialogField).controller!.text, '1');
    expect(find.text('Allowed range is 1 to 8. Saved as 1.'), findsOneWidget);
  });

  testWidgets('in-range input saves the typed value and closes the dialog', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '5');

    expect(saved, [5]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('valid input after an error closes the dialog', (tester) async {
    final saved = await openDialog(tester, min: 1, max: 8);
    await save(tester, 'abc');
    expect(find.byType(AlertDialog), findsOneWidget);

    await save(tester, '5');

    expect(saved, [5]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('without a range any integer is saved and the dialog closes', (
    tester,
  ) async {
    final saved = await openDialog(tester);

    await save(tester, '99999');

    expect(saved, [99999]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('values equal to the bounds are saved and the dialog closes', (
    tester,
  ) async {
    var saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '1');

    expect(saved, [1]);
    expect(find.byType(AlertDialog), findsNothing);

    saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '8');

    expect(saved, [8]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a negative number is clamped to the lower bound', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);

    await save(tester, '-5');

    expect(saved, [1]);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<TextField>(dialogField).controller!.text, '1');
    expect(find.text('Allowed range is 1 to 8. Saved as 1.'), findsOneWidget);
  });

  testWidgets('cancel after an out-of-range save keeps the saved value', (
    tester,
  ) async {
    final saved = await openDialog(tester, min: 1, max: 8);
    await save(tester, '99');
    expect(saved, [8]);

    await tester.tap(cancelButton);
    await tester.pumpAndSettle();

    expect(saved, [8]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('range notice is not truncated on a 360dp wide screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final saved = await openDialog(tester, min: 16, max: 8192);
    await save(tester, '99999');

    expect(saved, [8192]);
    const notice = 'Allowed range is 16 to 8192. Saved as 8192.';
    final paragraph = tester.renderObject<RenderParagraph>(find.text(notice));
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason:
          'range notice needs '
          '${paragraph.getMaxIntrinsicWidth(double.infinity)}dp '
          'but each line is only ${paragraph.size.width}dp wide',
    );
  });

  testWidgets('asserts when only one bound is given', (tester) async {
    late BuildContext context;
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (c, r, _) {
              context = c;
              ref = r;
              return const SizedBox();
            },
          ),
        ),
      ),
    );

    await expectLater(
      showNumberInputDialog(
        context,
        ref,
        title: 'Number',
        currentValue: 4,
        min: 1,
        onSave: (_) {},
      ),
      throwsAssertionError,
    );
  });
}
