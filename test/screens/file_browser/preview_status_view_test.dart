import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/file_browser/widgets/preview_status_view.dart';

import '../../helpers/fake_sftp_client.dart';
import 'helpers/markdown_preview_pump.dart' show bytes, pumpScreen;

/// Markdown 预览与文本预览共用的状态视图（PreviewStatusView /
/// PreviewTruncatedBanner）的测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 只渲染首帧：加载中的进度指示器会一直动画，不能用 pumpAndSettle。
  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
  }

  group('PreviewStatusView', () {
    testWidgets('loading 显示圆形进度指示器', (tester) async {
      await pump(tester, const PreviewStatusView.loading());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('error 显示错误文案和重试按钮，点重试调用 onRetry', (tester) async {
      var retries = 0;
      await pump(
        tester,
        PreviewStatusView.error(error: 'boom', onRetry: () => retries++),
      );

      expect(find.text('boom'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(retries, 1);
    });

    testWidgets('tooLarge 显示 mdFileTooLargeTitle 和带 MB 数的说明', (tester) async {
      await pump(tester, const PreviewStatusView.tooLarge(sizeMb: 3));

      expect(find.text('File is too large'), findsOneWidget);
      expect(
        find.text('This file is 3 MB and exceeds the preview limit.'),
        findsOneWidget,
      );
    });

    testWidgets('binary 显示 mdBinaryFile', (tester) async {
      await pump(tester, const PreviewStatusView.binary());

      expect(
        find.text('This file appears to be binary and cannot be previewed.'),
        findsOneWidget,
      );
    });

    testWidgets('empty 显示 mdEmpty，并且居中', (tester) async {
      await pump(tester, const PreviewStatusView.empty());

      expect(find.text('This file is empty.'), findsOneWidget);
      expect(
        tester.getCenter(find.byType(PreviewStatusView)),
        tester.getCenter(find.byType(Scaffold)),
      );
    });
  });

  testWidgets('PreviewTruncatedBanner 显示 mdTruncatedMessage', (tester) async {
    await pump(tester, const Column(children: [PreviewTruncatedBanner()]));

    expect(
      find.text(
        'This file is larger than the preview limit and has been truncated.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Markdown 预览的空文件状态使用共用状态视图', (tester) async {
    await pumpScreen(
      tester,
      sftpClient: FakeSftpClient(
        contentsByPath: {'/home/user/docs/readme.md': bytes('')},
      ),
    );

    // 共用视图自带居中和 32 像素内边距（见上面 empty 的用例）。
    expect(find.text('This file is empty.'), findsOneWidget);
    expect(find.byType(PreviewStatusView), findsOneWidget);
  });
}
