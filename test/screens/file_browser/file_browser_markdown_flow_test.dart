import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/markdown_preview_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/file_browser_screen.dart';
import 'package:flutter_muxpod/screens/file_browser/markdown_preview_screen.dart';

import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/fake_tmux_notifier.dart';

/// 记录 open 调用路径的 FakeSftpClient。
///
/// 用于验证 H-3（大小超限时不调用 load = 不发生 SFTP 读取）。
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

SftpName _dir(String name) => SftpName(
  filename: name,
  longname: 'drwxr-xr-x',
  attr: SftpFileAttrs(mode: SftpFileMode.value(0x41ED)),
);

/// 包含大小合适（20MB 以下）的 .md/.markdown 以及非目标文件与目录的
/// 列表 fixture。big.md 可通过 [size] 参数替换为超过 20MB。
_RecordingSftpClient _defaultSftp() {
  return _RecordingSftpClient(
    homeDirectory: '/home/user',
    entriesByPath: {
      '/home/user': [
        _dir('docs'),
        _file('readme.md', size: 2048),
        _file('notes.markdown', size: 1024),
        // .txt 是 R45 文本预览的对象，这里的“对象外文件”用白名单外的 .bin。
        _file('data.bin', size: 512),
        _file('big.md', size: maxPreviewBytes + 1),
      ],
    },
    contentsByPath: {
      '/home/user/readme.md': utf8.encode('# Hello\n\nMarkdown body'),
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 启动文件浏览器界面（SFTP fixture 为 [sftpClient]）。
  ///
  /// paneId '%0' 不存在于 tmuxState 中，因此回退到 SFTP home，
  /// 显示 ['/home/user'] 的列表（与 file_browser_provider_test 同型）。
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

  /// 消化 SnackBar 的自动 dismiss 定时器并清理。
  Future<void> drainSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  }

  AppLocalizations l10nOf(WidgetTester tester) =>
      AppLocalizations.of(tester.element(find.byType(FileBrowserScreen)));

  Finder menuButtonFor(String entryName) => find.descendant(
    of: find.ancestor(
      of: find.text(entryName),
      matching: find.byType(ListTile),
    ),
    matching: find.byIcon(Icons.more_vert),
  );

  group('FileBrowserScreen - .md/.markdown 点击分支（约定#2/#3）', () {
    testWidgets('点击大小合适的 .md 跳转到预览界面', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('readme.md'));
      await tester.pumpAndSettle();

      // push 到预览界面
      expect(find.byType(MarkdownPreviewScreen), findsOneWidget);
      // 预览界面开始实际读取（H-3: 界面侧 load、发生 SFTP open）
      expect(sftp.openedPaths, contains('/home/user/readme.md'));
      // 正文被渲染
      expect(find.text('Hello'), findsOneWidget);
    });

    testWidgets('点击超过 20MB 的 .md 只显示警告、不跳转、无 SFTP 读取', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());
      final l10n = l10nOf(tester);

      await tester.tap(find.text('big.md'));
      await tester.pump();

      // 只有警告 SnackBar（mdFileTooLargeTitle + 实际大小 MB、ceil）
      final mb = (entrySizeMb(maxPreviewBytes + 1));
      expect(
        find.text(
          '${l10n.mdFileTooLargeTitle}: ${l10n.mdFileTooLargeMessage(mb)}',
        ),
        findsOneWidget,
      );
      // 不跳转到预览界面
      expect(find.byType(MarkdownPreviewScreen), findsNothing);
      // H-3: 不调用 load（不发生 SFTP open）
      expect(sftp.openedPaths, isEmpty);

      await drainSnackBar(tester);
    });

    testWidgets('点击非 .md 文件仍按原样显示菜单（不跳转）', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('data.bin'));
      await tester.pumpAndSettle();

      // 打开操作菜单（BottomSheet）。不跳转预览
      expect(find.byType(MarkdownPreviewScreen), findsNothing);
      expect(find.byIcon(Icons.edit), findsOneWidget); // rename
      expect(find.byIcon(Icons.delete_outline), findsOneWidget); // delete
    });

    testWidgets('非 .md 文件的菜单中不显示 open（仅目录专用）', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(menuButtonFor('data.bin'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.folder_open), findsNothing); // 不显示 open
      expect(find.byIcon(Icons.edit), findsOneWidget); // rename 保持原样
    });

    testWidgets('目录的菜单中仍按原样显示 open', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(menuButtonFor('docs'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.folder_open), findsOneWidget);
    });

    testWidgets('通过 .md 的 more 菜单中的 open 跳转到预览界面（约定#2）', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(menuButtonFor('readme.md'));
      await tester.pumpAndSettle();

      // .md 的菜单中显示 open（与点击等价的入口）
      expect(find.byIcon(Icons.folder_open), findsOneWidget);

      await tester.tap(find.byIcon(Icons.folder_open));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownPreviewScreen), findsOneWidget);
      expect(sftp.openedPaths, contains('/home/user/readme.md'));
    });

    testWidgets('长按 .md 不显示菜单而是开始多选', (tester) async {
      await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.longPress(find.text('readme.md'));
      await tester.pumpAndSettle();

      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(4));
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(find.byIcon(Icons.folder_open), findsNothing);
    });

    testWidgets('点击 .markdown 扩展名同样跳转到预览界面（约定#3）', (tester) async {
      final sftp = await pumpScreen(tester, sftpClient: _defaultSftp());

      await tester.tap(find.text('notes.markdown'));
      await tester.pumpAndSettle();

      expect(find.byType(MarkdownPreviewScreen), findsOneWidget);
      // 因未提供 notes.markdown 的内容，SFTP 读取为空但跳转成立
      expect(sftp.openedPaths, contains('/home/user/notes.markdown'));
    });
  });
}

/// 将字节数向上取整为实际大小的 MB（与 mdFileTooLargeMessage 的 size 同式）。
int entrySizeMb(int bytes) => (bytes / (1024 * 1024)).ceil();
