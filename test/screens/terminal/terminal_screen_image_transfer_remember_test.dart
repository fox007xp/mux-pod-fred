import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_muxpod/providers/image_transfer_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/widgets/image_transfer_confirm_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/terminal_test_scaffold.dart';

// 传图片"记住这些设置"（审计项 23）在终端里的流程：
// - 确认框勾选"记住"且上传成功：本次选项存进设置，imageSkipConfirm 打开
// - 没勾选、取消、上传失败：设置都不变
// - imageSkipConfirm 打开：不再弹确认框，直接按设置里的值上传
// - imageSkipConfirm 关掉：恢复弹确认框

/// 1x1 PNG，当作选中的图片。
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

/// 记录 confirmAndUpload 收到的选项，用来核对"跳过确认"时取的是设置里的值。
class _RecordingImageTransferNotifier extends FakeImageTransferNotifier {
  ImageTransferOptions? lastOptions;

  @override
  Future<String?> confirmAndUpload({required ImageTransferOptions options}) {
    lastOptions = options;
    return super.confirmAndUpload(options: options);
  }
}

/// 打开一次图片来源面板再关掉（终端在这时注册图片传输监听），
/// 然后把图片传输状态推进到 confirming，相当于选图完成。
Future<void> _pickImage(
  WidgetTester tester,
  FakeImageTransferNotifier image,
) async {
  await tester.tap(find.byIcon(Icons.image_outlined));
  await tester.pumpAndSettle();
  await tester.tapAt(const Offset(20, 100));
  await tester.pumpAndSettle();

  image.emit(const ImageTransferState(phase: ImageTransferPhase.picking));
  await tester.pump();
  image.emit(
    ImageTransferState(
      phase: ImageTransferPhase.confirming,
      pickedImageBytes: _pixel,
      pickedImageName: 'pixel.png',
      pendingRemotePath: '/tmp/pixel.png',
    ),
  );
  await tester.pumpAndSettle();
}

ProviderContainer _containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(TerminalScreen)));

AppSettings _settingsOf(WidgetTester tester) =>
    _containerOf(tester).read(settingsProvider);

/// 在确认框里勾选"记住这些设置，不再询问"。
Future<void> _checkRemember(WidgetTester tester) async {
  await tester.tap(find.byType(Checkbox));
  await tester.pump();
}

void main() {
  testWidgets('勾选"记住"并上传成功：本次选项存进设置，imageSkipConfirm 打开', (tester) async {
    final image = FakeImageTransferNotifier()..uploadResult = '/tmp/upload.png';
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
    );
    await _pickImage(tester, image);
    expect(find.text('Upload Image'), findsOneWidget);

    // 在确认框里把各项改成与默认值不同的值
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    // 默认格式是 original，先切到 JPEG 才会显示质量滑块
    await tester.tap(find.text('JPEG'));
    await tester.pump();
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await tester.pump();
    await tester.tap(find.text('PNG'));
    await tester.tap(find.text('S'));
    await tester.tap(find.text('Bracketed Paste'));
    await tester.enterText(fields.at(1), '@{path}');
    await tester.enterText(fields.at(2), '800');
    await tester.enterText(fields.at(3), '600');
    await tester.tap(find.text('Auto Enter'));
    await tester.pump();

    await _checkRemember(tester);
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    final settings = _settingsOf(tester);
    expect(settings.imageSkipConfirm, isTrue);
    expect(settings.imageOutputFormat, 'png');
    expect(settings.imageJpegQuality, greaterThan(85));
    expect(settings.imageResizePreset, 'small');
    expect(settings.imageMaxWidth, 800);
    expect(settings.imageMaxHeight, 600);
    expect(settings.imagePathFormat, '@{path}');
    expect(settings.imageAutoEnter, isTrue);
    expect(settings.imageBracketedPaste, isTrue);
    // 远程路径每张图不同，不存进设置
    expect(settings.imageRemotePath, '/tmp/muxpod/');

    // 也写进了 SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('settings_image_skip_confirm'), isTrue);
    expect(prefs.getString('settings_image_path_format'), '@{path}');
    expect(prefs.getInt('settings_image_max_width'), 800);

    // 上传后按确认框里的选项把路径注入终端
    expect(client.writtenData, contains('\x1b[200~@/tmp/upload.png\x1b[201~'));
  });

  testWidgets('没勾选"记住"：上传成功后设置不变', (tester) async {
    final image = FakeImageTransferNotifier()..uploadResult = '/tmp/upload.png';
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
    );
    await _pickImage(tester, image);

    // 只对本次上传改一个选项
    await tester.tap(find.text('Bracketed Paste'));
    await tester.pump();
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    final settings = _settingsOf(tester);
    expect(settings.imageSkipConfirm, isFalse);
    expect(settings.imageBracketedPaste, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('settings_image_bracketed_paste'), isFalse);
    expect(prefs.containsKey('settings_image_skip_confirm'), isFalse);
  });

  testWidgets('勾选"记住"但上传失败：设置不变', (tester) async {
    // uploadResult 为 null 时 confirmAndUpload 返回 null
    final image = FakeImageTransferNotifier();
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
    );
    await _pickImage(tester, image);

    await tester.tap(find.text('Bracketed Paste'));
    await tester.pump();
    await _checkRemember(tester);
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();

    final settings = _settingsOf(tester);
    expect(settings.imageSkipConfirm, isFalse);
    expect(settings.imageBracketedPaste, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('settings_image_skip_confirm'), isFalse);
  });

  testWidgets('勾选"记住"后取消：设置不变', (tester) async {
    final image = FakeImageTransferNotifier()..uploadResult = '/tmp/upload.png';
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
    );
    await _pickImage(tester, image);

    await tester.tap(find.text('Bracketed Paste'));
    await tester.pump();
    await _checkRemember(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Upload Image'), findsNothing);
    final settings = _settingsOf(tester);
    expect(settings.imageSkipConfirm, isFalse);
    expect(settings.imageBracketedPaste, isFalse);
  });

  testWidgets('imageSkipConfirm 打开：不弹确认框，直接按设置里的值上传', (tester) async {
    final image = _RecordingImageTransferNotifier()
      ..uploadResult = '/tmp/upload.png';
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
      settings: const AppSettings(
        keepScreenOn: false,
        imageSkipConfirm: true,
        imageOutputFormat: 'jpeg',
        imageJpegQuality: 60,
        imageResizePreset: 'small',
        imageMaxWidth: 800,
        imageMaxHeight: 600,
        imagePathFormat: '@{path}',
        imageAutoEnter: false,
        imageBracketedPaste: true,
      ),
    );
    await _pickImage(tester, image);

    expect(find.byType(ImageTransferConfirmDialog), findsNothing);
    expect(find.text('Upload Image'), findsNothing);

    final options = image.lastOptions;
    expect(options, isNotNull);
    expect(options!.remotePath, '/tmp/pixel.png');
    expect(options.outputFormat, 'jpeg');
    expect(options.jpegQuality, 60);
    expect(options.resizePreset, ImageResizePreset.small);
    expect(options.customMaxWidth, 800);
    expect(options.customMaxHeight, 600);
    expect(options.pathFormat, '@{path}');
    expect(options.autoEnter, isFalse);
    expect(options.bracketedPaste, isTrue);
    expect(options.remember, isFalse);

    // 上传后按设置里的选项把路径注入终端
    expect(client.writtenData, contains('\x1b[200~@/tmp/upload.png\x1b[201~'));
  });

  testWidgets('imageSkipConfirm 关掉后恢复弹确认框', (tester) async {
    final image = _RecordingImageTransferNotifier()
      ..uploadResult = '/tmp/upload.png';
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      imageTransferNotifier: image,
      settings: const AppSettings(keepScreenOn: false, imageSkipConfirm: true),
    );
    await _pickImage(tester, image);
    expect(find.byType(ImageTransferConfirmDialog), findsNothing);
    // 等"已上传"提示条自动关闭，否则它会挡住底部的图片按钮
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 设置页"传图片前确认"开关重新打开时调用的就是这个 setter
    await _containerOf(
      tester,
    ).read(settingsProvider.notifier).setImageSkipConfirm(false);
    await _pickImage(tester, image);

    expect(find.text('Upload Image'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
