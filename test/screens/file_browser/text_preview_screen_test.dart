import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/markdown_preview_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/text_preview/text_preview_screen.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';

import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import 'helpers/markdown_preview_pump.dart'
    show
        FakeMarkdownPreviewNotifier,
        FlakySftpClient,
        RecordingSftpClient,
        bytes,
        mdEntry;

/// 文本预览对象（notes.txt）。
FileEntry _textEntry({int? size}) =>
    mdEntry(size: size, path: '/home/user/notes.txt');

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

/// 经真实 Provider 启动文本预览画面（SFTP fixture 为 [sftpClient]）。
Future<void> _pumpScreen(
  WidgetTester tester, {
  FakeSftpClient? sftpClient,
  FileEntry? entry,
}) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final client = FakeSshClient()..sftpClient = sftpClient ?? FakeSftpClient();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
      ],
      child: _app(
        TextPreviewScreen(connectionId: 'conn1', entry: entry ?? _textEntry()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 用 stub Notifier（markdownPreviewProvider override）启动画面。
///
/// [notifier] 的初始状态即画面看到的状态；load 调用次数记录在 notifier 上。
Future<void> _pumpScreenWithNotifier(
  WidgetTester tester,
  FakeMarkdownPreviewNotifier notifier,
) async {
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
      child: _app(
        TextPreviewScreen(connectionId: 'conn1', entry: _textEntry()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TextPreviewScreen - 基本显示', () {
    testWidgets('标题显示 textPreviewTitle，正文是等宽字体的可选择文本', (tester) async {
      await _pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {
            '/home/user/notes.txt': bytes('line one\nline two\n'),
          },
        ),
      );

      expect(find.text('Text preview'), findsOneWidget);
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, 'line one\nline two\n');
      expect(body.style?.fontFamily, AppTheme.monoTextStyle.fontFamily);
    });

    testWidgets('标题下方显示文件名（12 号字）', (tester) async {
      await _pumpScreen(tester);

      final name = tester.widget<Text>(find.text('notes.txt'));
      expect(name.style?.fontSize, 12);
      // 文件名在标题下方。
      expect(
        tester.getTopLeft(find.text('notes.txt')).dy,
        greaterThan(tester.getBottomLeft(find.text('Text preview')).dy),
      );
    });

    testWidgets('首帧后由画面侧发起 load，并把文本预览的 2MB 上限传给 provider', (tester) async {
      final notifier = FakeMarkdownPreviewNotifier(
        const MarkdownPreviewState(),
      );
      await _pumpScreenWithNotifier(tester, notifier);

      // 与 Markdown 预览同一约定（H-3）：load 由画面侧在首帧后发起。
      expect(notifier.loadCalls, 1);
      expect(notifier.lastMaxBytes, maxTextPreviewBytes);
    });

    testWidgets('load 发起前正文显示加载中，不显示空文件提示', (tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final sftp = FakeSftpClient(
        contentsByPath: {'/home/user/notes.txt': bytes('hello\n')},
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sshProvider.overrideWith(
              () => FakeSshNotifier(client: FakeSshClient()..sftpClient = sftp),
            ),
          ],
          child: _app(
            TextPreviewScreen(connectionId: 'conn1', entry: _textEntry()),
          ),
        ),
      );
      // pumpWidget 结束时首帧已经渲染完，load 刚在 postFrame 回调里发起，
      // 当前界面还是 load 发起之前的那一帧。
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('This file is empty.'), findsNothing);

      await tester.pumpAndSettle();

      expect(find.text('This file is empty.'), findsNothing);
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, 'hello\n');
    });
  });

  group('TextPreviewScreen - 状态显示', () {
    testWidgets('空文件显示 mdEmpty', (tester) async {
      await _pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {'/home/user/notes.txt': bytes('')},
        ),
      );

      expect(find.text('This file is empty.'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('读取失败显示 mdLoadFailed 和 mdRetry，重试后恢复', (tester) async {
      final sftpClient = FlakySftpClient(
        contentsByPath: {'/home/user/notes.txt': bytes('recovered\n')},
      );
      await _pumpScreen(tester, sftpClient: sftpClient);

      expect(find.textContaining('Failed to load'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // 相当于重连后恢复 SFTP，再点重试。
      sftpClient.failOpen = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to load'), findsNothing);
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, 'recovered\n');
    });

    testWidgets('二进制文件显示 mdBinaryFile，不显示正文', (tester) async {
      final binary = Uint8List.fromList([...bytes('fake log\n'), 0x00, 0x01]);
      await _pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {'/home/user/notes.txt': binary},
        ),
      );

      expect(
        find.text('This file appears to be binary and cannot be previewed.'),
        findsOneWidget,
      );
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('超过文本预览上限（2MB）的条目显示 mdFileTooLarge 提示，不读取 SFTP', (
      tester,
    ) async {
      final sftpClient = RecordingSftpClient();
      await _pumpScreen(
        tester,
        sftpClient: sftpClient,
        entry: _textEntry(size: maxTextPreviewBytes + 1),
      );

      expect(find.text('File is too large'), findsOneWidget);
      expect(
        find.textContaining('This file is 3 MB and exceeds the preview limit.'),
        findsOneWidget,
      );
      expect(sftpClient.openedPaths, isEmpty);
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('大小未知的条目在读取前按 2MB 上限拒绝，不排版正文', (tester) async {
      // 一览里拿不到 size（null）时，跳转前的检查放行；实际上限由读取前的
      // stat 检查把关（文本预览把 2MB 上限传给 provider）。
      final oversized = Uint8List(maxTextPreviewBytes + 1);
      await _pumpScreen(
        tester,
        sftpClient: RecordingSftpClient(
          contentsByPath: {'/home/user/notes.txt': oversized},
        ),
        entry: _textEntry(),
      );

      expect(find.text('File is too large'), findsOneWidget);
      expect(
        find.textContaining('This file is 3 MB and exceeds the preview limit.'),
        findsOneWidget,
      );
      expect(find.byType(SelectableText), findsNothing);
    });

    testWidgets('恰好 2MB 的文本文件完整显示，不带截断横幅', (tester) async {
      const line = '2026-12-19 00:00:00 INFO sample log line padding\n';
      final content = bytes(line * (maxTextPreviewBytes ~/ line.length));
      await _pumpScreen(
        tester,
        sftpClient: FakeSftpClient(
          contentsByPath: {'/home/user/notes.txt': content},
        ),
        entry: _textEntry(size: maxTextPreviewBytes),
      );

      // 上限本身不算超限：正文完整、没有截断提示。
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data!.length, content.length);
      expect(
        find.text(
          'This file is larger than the preview limit and has been truncated.',
        ),
        findsNothing,
      );
    });

    testWidgets('被截断时显示 mdTruncatedMessage 横幅和正文', (tester) async {
      await _pumpScreenWithNotifier(
        tester,
        FakeMarkdownPreviewNotifier(
          const MarkdownPreviewState(
            content: 'first part\nbody text',
            isTruncated: true,
          ),
        ),
      );

      expect(
        find.text(
          'This file is larger than the preview limit and has been truncated.',
        ),
        findsOneWidget,
      );
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, 'first part\nbody text');
    });
  });
}
