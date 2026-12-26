import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/markdown_preview_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/markdown_preview_screen.dart';
import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import 'helpers/markdown_preview_pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('MarkdownPreviewScreen - 基本表示', () {
    testWidgets('显示 AppBar 标题与文件名', (tester) async {
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/docs/readme.md': bytes('# Title\n\nHello **world**\n'),
          },
        ),
      );
      expect(find.text('Markdown Preview'), findsOneWidget); // mdPreviewTitle
      expect(find.text('readme.md'), findsOneWidget); // 文件名
      // 默认是 Rendered 模式（D-4）
      expect(find.text('Title', findRichText: true), findsOneWidget);
      expect(find.textContaining('world', findRichText: true), findsOneWidget);
    });

    testWidgets('H-3：initState 后的首个 postFrame 开始加载', (tester) async {
      final notifier = FakeMarkdownPreviewNotifier(
        const MarkdownPreviewState(),
      );
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sshProvider.overrideWith(
              () => FakeSshNotifier(client: FakeSshClient()),
            ),
            markdownPreviewProvider.overrideWith(() => notifier),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MarkdownPreviewScreen(
              connectionId: 'conn1',
              entry: mdEntry(),
            ),
          ),
        ),
      );
      // 首帧之后（postFrameCallback）才开始加载（H-3）
      expect(notifier.loadCalls, 1);
      expect(find.text('Markdown Preview'), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });

  group('MarkdownPreviewScreen - Raw/Rendered 切换', () {
    testWidgets('支持 Rendered→Raw（SelectableText）→Rendered 往返切换', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/docs/readme.md': bytes(
              '# Title\n\nLine one\n\nLine two\n',
            ),
          },
        ),
      );
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(MarkdownCodeBlock), findsNothing);
      expect(find.text('Title', findRichText: true), findsOneWidget);

      // → Raw
      await tester.tap(find.text('Raw'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('Title', findRichText: true), findsNothing);

      // → 切回 Rendered
      await tester.tap(find.text('Rendered'));
      await tester.pumpAndSettle();
      expect(find.text('Title', findRichText: true), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('切换时把当前视图的滚动比例应用到另一视图（共识 #5）', (tester) async {
      final paragraphs = List.generate(
        150,
        (i) => 'Paragraph number $i with some content text.\n\n',
      ).join();
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/docs/readme.md': bytes('# Header\n\n$paragraphs'),
          },
        ),
      );

      // 在 Rendered（默认）视图上拖动滚动
      //（使用最外层 .first，排除 SelectableText 等内部 Scrollable）
      final renderedScrollable = find
          .descendant(
            of: find.byKey(MarkdownPreviewScreen.renderedScrollKey),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(
        find.byKey(MarkdownPreviewScreen.renderedScrollKey),
        const Offset(0, -2000),
      );
      await tester.pump();
      final renderedPos = tester
          .state<ScrollableState>(renderedScrollable)
          .position;
      expect(renderedPos.pixels, greaterThan(0));
      expect(renderedPos.maxScrollExtent, greaterThan(0));
      final ratio = renderedPos.pixels / renderedPos.maxScrollExtent;
      expect(ratio, greaterThan(0));

      // → 切换到 Raw（postFrame 中 jumpTo(原滚动比例 × 新 maxScrollExtent)）
      await tester.tap(find.text('Raw'));
      await tester.pump();
      await tester.pump();

      final rawScrollable = find
          .descendant(
            of: find.byKey(MarkdownPreviewScreen.rawScrollKey),
            matching: find.byType(Scrollable),
          )
          .first;
      final rawPos = tester.state<ScrollableState>(rawScrollable).position;
      expect(rawPos.maxScrollExtent, greaterThan(0));
      expect(
        rawPos.pixels,
        closeTo(ratio * rawPos.maxScrollExtent, 0.001),
        reason: '切换后另一视图滚动到比例 × 新 maxScrollExtent 的位置',
      );
    });
  });

  group('MarkdownPreviewScreen - 状態表示', () {
    testWidgets('空文件显示 mdEmpty', (tester) async {
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {'/home/user/docs/readme.md': bytes('')},
        ),
      );
      expect(find.text('This file is empty.'), findsOneWidget);
    });

    testWidgets('拉取失败显示 mdLoadFailed + mdRetry 并在重试后恢复', (tester) async {
      final sftpClient = FlakySftpClient(
        contentsByPath: {'/home/user/docs/readme.md': bytes('# Recovered\n')},
      );
      await pumpScreen(tester, sftpClient: sftpClient);

      expect(find.textContaining('Failed to load'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // 模拟重连：恢复 SFTP 后点击重试
      sftpClient.failOpen = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to load'), findsNothing);
      expect(find.text('Recovered', findRichText: true), findsOneWidget);
    });

    testWidgets('二进制 .md 显示 mdBinaryFile 而不渲染正文', (tester) async {
      final binary = Uint8List.fromList([
        ...bytes('# fake md\n'),
        0x00,
        0x01,
        0x02,
        0x03,
      ]);
      await pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {'/home/user/docs/readme.md': binary},
        ),
      );
      expect(
        find.text('This file appears to be binary and cannot be previewed.'),
        findsOneWidget,
      );
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text('fake md', findRichText: true), findsNothing);
    });

    testWidgets('超过 20MB 显示 mdFileTooLarge 警告且不访问 SFTP（H-3）', (tester) async {
      final sftpClient = RecordingSftpClient();
      await pumpScreen(
        tester,
        sftpClient: sftpClient,
        entry: mdEntry(size: maxPreviewBytes + 1),
      );
      expect(find.text('File is too large'), findsOneWidget);
      expect(
        find.textContaining(
          'This file is 21 MB and exceeds the preview limit.',
        ),
        findsOneWidget,
      );
      expect(sftpClient.openedPaths, isEmpty); // 拒绝时不读取内容
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('触发截断保护时显示 mdTruncatedMessage 提示条和正文', (tester) async {
      await pumpScreenWithState(
        tester,
        const MarkdownPreviewState(
          content: '# Truncated\n\nbody text',
          isTruncated: true,
        ),
      );
      expect(
        find.text(
          'This file is larger than the preview limit and has been truncated.',
        ),
        findsOneWidget,
      );
      expect(find.text('Truncated', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('body text', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('同时是二进制且被截断时优先显示二进制提示（评审 #3 LOW-2）', (tester) async {
      await pumpScreenWithState(
        tester,
        const MarkdownPreviewState(isBinary: true, isTruncated: true),
      );
      expect(
        find.text('This file appears to be binary and cannot be previewed.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('truncated'),
        findsNothing,
        reason: '不展示正文内容因此不显示截断提示条',
      );
    });
  });
}
