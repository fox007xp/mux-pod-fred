import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/file_browser_screen.dart';
import 'package:flutter_muxpod/screens/file_browser/markdown_preview_screen.dart';
import 'package:flutter_muxpod/screens/file_browser/text_preview/text_preview_screen.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';

import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/fake_tmux_notifier.dart';

/// 记录 open 调用路径的 FakeSftpClient。
///
/// 用于验证超限文件不发生 SFTP 读取。
class _RecordingSftpClient extends FakeSftpClient {
  final List<String> openedPaths = [];

  _RecordingSftpClient({
    super.entriesByPath,
    super.contentsByPath,
    super.homeDirectory,
  });

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    openedPaths.add(path);
    return super.open(path, mode: mode);
  }
}

SftpName _file(String name, {required int size}) => SftpName(
  filename: name,
  longname: '-rw-r--r--',
  attr: SftpFileAttrs(mode: SftpFileMode.value(0x81A4), size: size),
);

/// 文本文件（白名单内）、非文本文件、文本预览上限边界（2MB、2MB+1）、
/// 同样大小的 .md 混合的一览 fixture。
_RecordingSftpClient _defaultSftp() {
  return _RecordingSftpClient(
    homeDirectory: '/home/user',
    entriesByPath: {
      '/home/user': [
        _file('notes.txt', size: 512),
        _file('server.LOG', size: 64),
        _file('data.bin', size: 64),
        _file('Makefile', size: 64),
        _file('mid.log', size: maxTextPreviewBytes),
        _file('huge.log', size: maxTextPreviewBytes + 1),
        _file('bigdoc.md', size: maxTextPreviewBytes + 1),
        _file('readme.md', size: 1024),
      ],
    },
    contentsByPath: {
      '/home/user/notes.txt': utf8.encode('line one\nline two\n'),
      '/home/user/server.LOG': utf8.encode('started\n'),
      '/home/user/readme.md': utf8.encode('# Hello\n\nMarkdown body'),
    },
  );
}

const _notesContent = 'line one\nline two\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 启动文件浏览画面（SFTP fixture 为 [sftpClient]）。
  ///
  /// paneId '%0' 不存在于 tmuxState，因此回退到 SFTP home，
  /// 显示 ['/home/user'] 的一览（与 file_browser_markdown_flow_test 同型）。
  Future<_RecordingSftpClient> pumpScreen(
    WidgetTester tester, {
    required _RecordingSftpClient sftpClient,
  }) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
          tmuxProvider.overrideWith(
            () => FakeTmuxNotifier(initialState: const TmuxState()),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const FileBrowserScreen(connectionId: 'conn1', paneId: '%0'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return sftpClient;
  }

  /// 消化 SnackBar 的自动关闭计时器，完成清理。
  Future<void> drainSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  Finder menuButtonFor(String entryName) => find.descendant(
    of: find.ancestor(
      of: find.text(entryName),
      matching: find.byType(ListTile),
    ),
    matching: find.byIcon(Icons.more_vert),
  );

  group('FileBrowserScreen - 文本文件预览（R45）', () {
    testWidgets('点击 .txt 进入文本预览：等宽字体的可选择文本，不走 Markdown 预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('notes.txt'));
      await tester.pumpAndSettle();

      expect(find.byType(TextPreviewScreen), findsOneWidget);
      expect(find.byType(MarkdownPreviewScreen), findsNothing);
      expect(find.text('Text preview'), findsOneWidget);
      // 正文经既有读取路径（markdownPreviewProvider → SFTP open）取得。
      expect(sftp.openedPaths, contains('/home/user/notes.txt'));
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, _notesContent);
      expect(body.style?.fontFamily, AppTheme.monoTextStyle.fontFamily);
    });

    testWidgets('扩展名比较忽略大小写：.LOG 也进入文本预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('server.LOG'));
      await tester.pumpAndSettle();

      expect(find.byType(TextPreviewScreen), findsOneWidget);
      expect(sftp.openedPaths, contains('/home/user/server.LOG'));
      final body = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(body.data, 'started\n');
    });

    testWidgets('非文本文件（白名单外扩展名、无扩展名）点击仍弹操作菜单，不进预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      for (final name in ['data.bin', 'Makefile']) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();

        // 操作菜单（BottomSheet）打开，预览画面不出现。
        expect(find.byType(TextPreviewScreen), findsNothing, reason: name);
        expect(find.byIcon(Icons.edit), findsOneWidget, reason: name);
        expect(find.byIcon(Icons.delete_outline), findsOneWidget, reason: name);

        // 点击遮罩关闭菜单，再验证下一个文件。
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
      }

      expect(sftp.openedPaths, isEmpty);
    });

    testWidgets('2MB 以内（含 2MB）的文本文件进入文本预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('mid.log'));
      await tester.pumpAndSettle();

      expect(find.byType(TextPreviewScreen), findsOneWidget);
      expect(sftp.openedPaths, contains('/home/user/mid.log'));
    });

    testWidgets('超过 2MB 的文本文件只提示、不跳转、不读取（文本预览上限 2MB）', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());
      final l10n = AppLocalizations.of(
        tester.element(find.byType(FileBrowserScreen)),
      );

      await tester.tap(find.text('huge.log'));
      await tester.pump();

      final mb = ((maxTextPreviewBytes + 1) / (1024 * 1024)).ceil();
      expect(
        find.text(
          '${l10n.mdFileTooLargeTitle}: ${l10n.mdFileTooLargeMessage(mb)}',
        ),
        findsOneWidget,
      );
      expect(find.byType(TextPreviewScreen), findsNothing);
      expect(sftp.openedPaths, isEmpty);

      await drainSnackBar(tester);
    });

    testWidgets('同样大小的 .md 不受文本预览 2MB 上限影响，仍进入 Markdown 预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('bigdoc.md'));
      await tester.pumpAndSettle();

      // Markdown 预览的上限仍是 20MB，2MB+1 的 .md 照常进入预览并读取。
      expect(find.byType(MarkdownPreviewScreen), findsOneWidget);
      expect(sftp.openedPaths, contains('/home/user/bigdoc.md'));
    });

    testWidgets('文本文件的 more 菜单显示“打开”，点“打开”进入文本预览', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(menuButtonFor('notes.txt'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.folder_open), findsOneWidget);

      await tester.tap(find.byIcon(Icons.folder_open));
      await tester.pumpAndSettle();

      expect(find.byType(TextPreviewScreen), findsOneWidget);
      expect(sftp.openedPaths, contains('/home/user/notes.txt'));
    });

    testWidgets('非文本文件的 more 菜单不显示“打开”', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(menuButtonFor('data.bin'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.folder_open), findsNothing);
      expect(find.byIcon(Icons.edit), findsOneWidget);
    });

    testWidgets('.md 仍走 Markdown 预览，不进入文本预览', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('readme.md'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownPreviewScreen), findsOneWidget);
      expect(find.byType(TextPreviewScreen), findsNothing);
    });
  });
}
