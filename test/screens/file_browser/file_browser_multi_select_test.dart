import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/batch_destination_picker_provider.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/providers/file_browser_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/file_browser_screen.dart';
import 'package:flutter_muxpod/services/download/batch_destination_picker.dart';
import 'package:flutter_muxpod/services/download/download_destination.dart';
import 'package:flutter_muxpod/services/download/file_destination.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';

import '../../helpers/fake_file_browser_notifier.dart';
import '../../helpers/fake_settings_notifier.dart';
import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';

/// 继承 FakeSftpClient 的 download 系测试用客户端（与 wave2 的
/// file_browser_download_flow_test 同型）。
class _TestSftpClient extends FakeSftpClient {
  _TestSftpClient({required super.contentsByPath});

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    final content = contentsByPath[path];
    if (content != null) {
      return SftpFileAttrs(
        mode: SftpFileMode.value(0x81A4),
        size: content.length,
        modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
      );
    }
    return super.stat(path, followLink: followLink);
  }

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    return FakeSftpFile(this, contentsByPath[path] ?? Uint8List(0));
  }
}

/// 批量下载的保存位置选择器 fake（用于验证下载链路）。
///
/// 原样返回 [result]（null 表示取消保存位置），并记录 pick 调用次数。
class FakeBatchDestinationPicker implements BatchDestinationPicker {
  FakeBatchDestinationPicker({this.result});

  final DownloadDestination? result;
  int pickCalls = 0;

  @override
  Future<DownloadDestination?> pick() async {
    pickCalls++;
    return result;
  }
}

FileEntry _file(String name) => FileEntry(
  name: name,
  fullPath: '/home/user/$name',
  isDirectory: false,
  size: 300,
);

FileEntry _dir(String name) =>
    FileEntry(name: name, fullPath: '/home/user/$name', isDirectory: true);

FileEntry _symlink(String name) => FileEntry(
  name: name,
  fullPath: '/home/user/$name',
  isDirectory: false,
  isSymlink: true,
  size: 300,
);

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

/// 下载的真实 IO（写入设备、预扫描的 exists）在 FakeAsync 区域中
/// 无法完成，因此用 `tester.runAsync` 转动真实事件循环推进到完成。
/// 覆盖从开始选择（selecting、预扫描）到传输（downloading）的过程。
Future<void> _settleTransfer(
  WidgetTester tester,
  ProviderContainer container,
) async {
  const timeout = Duration(seconds: 10);
  final sw = Stopwatch()..start();
  while (const {
    DownloadPhase.idle,
    DownloadPhase.selecting,
    DownloadPhase.downloading,
  }.contains(container.read(downloadProvider).phase)) {
    if (sw.elapsed > timeout) {
      fail(
        'transfer did not settle: ${container.read(downloadProvider).phase}',
      );
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

Future<ProviderContainer> _pumpScreen(
  WidgetTester tester, {
  required FakeSshClient sshClient,
  required List<FileEntry> entries,
  required String appDocs,
  BatchDestinationPicker? picker,
}) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_pathProviderChannel, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return appDocs;
        }
        return null;
      });

  final container = ProviderContainer(
    overrides: [
      fileBrowserProvider.overrideWith(
        () => FakeFileBrowserNotifier(entries: entries),
      ),
      sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
      settingsProvider.overrideWith(
        () => FakeSettingsNotifier(settings: const AppSettings()),
      ),
      if (picker != null)
        batchDestinationPickerProvider.overrideWithValue(picker),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FileBrowserScreen(connectionId: 'test-conn'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// 通过 tooltip 获取 AppBar 的批量下载 IconButton。
IconButton _batchDownloadButton(WidgetTester tester) =>
    tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip('Batch download'),
        matching: find.byType(IconButton),
      ),
    );

/// 按列表返回选择模式下的复选框值（按 entries 的显示顺序）。
List<bool?> _checkboxValues(WidgetTester tester) => tester
    .widgetList<Checkbox>(find.byType(Checkbox))
    .map((c) => c.value)
    .toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late String appDocs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('file_browser_ms_');
    appDocs = '${tmp.path}/docs';
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 删除失败不在验证范围内。
    }
  });

  group('多选模式（T15、验收⑧）', () {
    testWidgets('普通模式在每个条目的右端显示 more_vert 菜单', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_dir('docs'), _file('a.txt'), _symlink('lnk')],
        appDocs: appDocs,
      );

      expect(find.byIcon(Icons.more_vert), findsNWidgets(3));
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      final moreTooltip = MaterialLocalizations.of(
        tester.element(find.byType(FileBrowserScreen)),
      ).moreButtonTooltip;
      expect(find.byTooltip(moreTooltip), findsNWidgets(3));
    });

    testWidgets('长按文件进入选择模式、显示件数与复选框', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_file('a.txt'), _file('b.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pumpAndSettle();

      // AppBar 上显示选中件数（1 selected）与复选框（2 个可选文件）。
      expect(find.text('1 selected'), findsOneWidget);
      final values = _checkboxValues(tester);
      expect(values, [true, false]);
    });

    testWidgets('点击可切换选中状态并更新件数', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_file('a.txt'), _file('b.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pump();
      await tester.tap(find.text('b.txt'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.text('a.txt'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      expect(_checkboxValues(tester), [false, true]);
    });

    testWidgets('选择模式只给文件显示 Checkbox，directory/symlink 右端无操作', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_dir('docs'), _file('a.txt'), _symlink('lnk')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pumpAndSettle();

      expect(find.byType(Checkbox), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsNothing);

      await tester.longPress(find.text('lnk'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Rename'), findsNothing);
    });

    testWidgets('选中 0 项时批量下载按钮禁用', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_file('a.txt'), _file('b.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pump();
      // 取消全部选中 → 0 项
      await tester.tap(find.text('a.txt'));
      await tester.pump();

      expect(find.text('0 selected'), findsOneWidget);
      expect(_batchDownloadButton(tester).onPressed, isNull);
    });

    testWidgets('点解除按钮退出选择模式（清空选中、恢复普通 AppBar）', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_file('a.txt'), _file('b.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pumpAndSettle();

      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('1 selected'), findsNothing);
      // 普通 AppBar 的排序菜单恢复
      expect(find.byTooltip('Sort'), findsOneWidget);
    });

    testWidgets('长按目录不进入选择模式，仍是原有操作菜单（不显示 download）', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_dir('docs'), _file('a.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('docs'));
      await tester.pumpAndSettle();

      expect(find.byType(Checkbox), findsNothing); // 不进入选择模式
      expect(find.text('Open'), findsOneWidget); // 目录菜单
      expect(find.text('Download'), findsNothing); // 仅文件
    });

    testWidgets('长按符号链接不可选择、显示操作菜单（不显示 download）', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_symlink('lnk'), _file('a.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('lnk'));
      await tester.pumpAndSettle();

      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Download'), findsNothing); // 符号链接不在范围内
      expect(find.text('Rename'), findsOneWidget);
    });

    testWidgets('批量下载: 选中 2 项 → 选 1 次保存位置 → 依次传输完成、生成 2 个文件', (tester) async {
      // 预先创建选择器返回的保存目录（FileDestination 写入位置）。
      Directory('$appDocs/downloads').createSync(recursive: true);
      final content = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(
          contentsByPath: {
            '/home/user/a.txt': content,
            '/home/user/b.txt': content,
          },
        );
      final picker = FakeBatchDestinationPicker(
        result: FileDestination('$appDocs/downloads'),
      );
      final container = await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_file('a.txt'), _file('b.txt')],
        appDocs: appDocs,
        picker: picker,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pump();
      await tester.tap(find.text('b.txt'));
      await tester.pump();

      await tester.tap(find.byTooltip('Batch download'));
      await tester.pump();
      // OS 文件夹选择器（FakePicker）只被调用 1 次，传输随即开始。
      // 传输中的进度弹窗会对未开始项播放不定进度动画，
      // 所以不用 pumpAndSettle，而用 pump + runAsync（真实 IO）推进到完成。
      await _settleTransfer(tester, container);
      await tester.pumpAndSettle(); // 确认进度弹窗自动关闭后的状态

      final state = container.read(downloadProvider);
      expect(state.phase, DownloadPhase.completed);
      expect(state.completedCount, 2);
      expect(state.failedCount, 0);
      // 保存位置选择器只调用 1 次（把选中的 2 项依次写入同一目录）。
      expect(picker.pickCalls, 1);
      expect(File('$appDocs/downloads/a.txt').existsSync(), isTrue);
      expect(File('$appDocs/downloads/b.txt').existsSync(), isTrue);
      // 不调用 SftpClient.close()（防止通道耗尽，closeCalls==0）
      expect(sshClient.sftpClient.closeCalls, 0);
    });

    testWidgets('选择模式下点击目录会导航并解除选择', (tester) async {
      final sshClient = FakeSshClient()
        ..sftpClient = _TestSftpClient(contentsByPath: {});
      final container = await _pumpScreen(
        tester,
        sshClient: sshClient,
        entries: [_dir('docs'), _file('a.txt')],
        appDocs: appDocs,
      );

      await tester.longPress(find.text('a.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('docs'));
      await tester.pumpAndSettle();

      final notifier =
          container.read(fileBrowserProvider.notifier)
              as FakeFileBrowserNotifier;
      expect(notifier.navigatedPaths, ['/home/user/docs']);
      expect(find.byType(Checkbox), findsNothing); // 取消选择
    });
  });
}
