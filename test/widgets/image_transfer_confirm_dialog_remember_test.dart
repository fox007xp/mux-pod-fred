import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/widgets/image_transfer_confirm_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

// 传图片确认框的"记住这些设置，不再询问"勾选框：返回值带 remember 标记。

/// 1x1 PNG，确认框顶部的预览用它。
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

const _rememberLabel = "Remember these settings and don't ask again";

/// showDialog 的返回值在测试里通过它取回。
class _Harness {
  ImageTransferOptions? result;
}

Future<_Harness> _openDialog(
  WidgetTester tester, {
  // 默认的 800x600 画布偏矮，确认框内容放不下；这里用高一点的画布
  Size size = const Size(900, 1900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final harness = _Harness();
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              harness.result = await ImageTransferConfirmDialog.show(
                context,
                remotePath: '/tmp/pixel.png',
                imageBytes: _pixel,
                imageName: 'pixel.png',
                settings: const AppSettings(),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return harness;
}

void main() {
  testWidgets('确认框显示"记住"勾选框，默认不勾选', (tester) async {
    await _openDialog(tester);

    expect(find.text(_rememberLabel), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
  });

  testWidgets('小屏（360x640）上不滚动就能点到勾选框', (tester) async {
    await _openDialog(tester, size: const Size(360, 640));

    expect(find.byType(Checkbox).hitTestable(), findsOneWidget);
  });

  testWidgets('小屏（360x800）上展开 Advanced 后，不滚动仍能点到勾选框', (tester) async {
    await _openDialog(tester, size: const Size(360, 800));
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(find.text('Remote Path'), findsOneWidget);

    expect(find.byType(Checkbox).hitTestable(), findsOneWidget);
  });

  testWidgets('不勾选时上传，返回的 remember 为 false', (tester) async {
    final harness = await _openDialog(tester);

    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    expect(harness.result, isNotNull);
    expect(harness.result!.remember, isFalse);
  });

  testWidgets('勾选后上传，返回的 remember 为 true，其余选项照常返回', (tester) async {
    final harness = await _openDialog(tester);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    // 同时改一个本次上传的选项，确认 remember 不影响它们
    await tester.tap(find.text('Bracketed Paste'));
    await tester.pump();
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    expect(harness.result, isNotNull);
    expect(harness.result!.remember, isTrue);
    expect(harness.result!.remotePath, '/tmp/pixel.png');
    expect(harness.result!.outputFormat, 'original');
    expect(harness.result!.bracketedPaste, isTrue);
  });
}
