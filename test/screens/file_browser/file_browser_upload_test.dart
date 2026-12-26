import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/file_browser_screen.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';
import '../../helpers/fake_tmux_notifier.dart';

/// 测试用 [PlatformFile] 实现类。
base class FakePlatformFile extends PlatformFile {
  @override
  final String name;

  @override
  final Uri uri;

  final Uint8List content;

  FakePlatformFile(this.name, {List<int>? content})
    : content = Uint8List.fromList(content ?? const []),
      uri = Uri.file('/local/$name');

  @override
  XFile get xFile => XFile.fromData(content, name: name);

  @override
  Future<int> length() async => content.length;

  @override
  Future<Uint8List> readAsBytes() async => content;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(content);
}

/// 读取流进度可由外部控制的 [PlatformFile]。
base class ControlledPlatformFile extends FakePlatformFile {
  final StreamController<Uint8List> controller = StreamController();

  ControlledPlatformFile(super.name);

  @override
  Stream<Uint8List> readAsByteStream() => controller.stream;
}

/// pickFiles 返回固定列表的 fake 平台实现。
class FakeFilePickerPlatform extends FilePickerPlatform {
  List<PlatformFile> filesToReturn = [];

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = true,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    Object? androidSafOptions,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    return filesToReturn;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFilePickerPlatform picker;
  late FakeSshClient ssh;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    picker = FakeFilePickerPlatform();
    FilePickerPlatform.instance = picker;
    ssh = FakeSshClient();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sshProvider.overrideWith(() => FakeSshNotifier(client: ssh)),
          tmuxProvider.overrideWith(
            () => FakeTmuxNotifier(initialState: const TmuxState()),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const FileBrowserScreen(connectionId: 'c1'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('显示上传按钮', (tester) async {
    await pumpScreen(tester);
    expect(find.byTooltip('上传'), findsOneWidget);
  });

  testWidgets('无冲突：选择 → 传输 → 成功 SnackBar 显示远端路径', (tester) async {
    await pumpScreen(tester);
    picker.filesToReturn = [
      FakePlatformFile('a.txt', content: [1, 2, 3]),
    ];

    await tester.tap(find.byTooltip('上传'));
    await tester.pumpAndSettle();

    // 初始目录为主目录（FakeSshClient 中 SFTP fake 的主目录）
    expect(find.text('已上传到 /home/user/a.txt'), findsOneWidget);
    expect(ssh.sftpClient.openedFiles, hasLength(1));
    expect(ssh.sftpClient.openedFiles.single.content, [1, 2, 3]);
    expect(ssh.sftpClient.removeCalls, isEmpty);
  });

  testWidgets('有冲突：覆盖确认弹窗 → 用原名覆盖传输', (tester) async {
    ssh.sftpClient = FakeSftpClient(entriesByPath: {'/home/user/a.txt': []});
    await pumpScreen(tester);
    picker.filesToReturn = [
      FakePlatformFile('a.txt', content: [9]),
    ];

    await tester.tap(find.byTooltip('上传'));
    await tester.pumpAndSettle();

    // 基础层的覆盖确认对话框（单文件模式）
    expect(find.text('文件已存在'), findsOneWidget);
    expect(find.text('覆盖'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    await tester.tap(find.text('覆盖'));
    await tester.pumpAndSettle();

    expect(find.text('已上传到 /home/user/a.txt'), findsOneWidget);
    expect(ssh.sftpClient.openedFiles, hasLength(1));
  });

  testWidgets('有冲突：重命名为唯一名后传输', (tester) async {
    ssh.sftpClient = FakeSftpClient(entriesByPath: {'/home/user/a.txt': []});
    await pumpScreen(tester);
    picker.filesToReturn = [
      FakePlatformFile('a.txt', content: [9]),
    ];

    await tester.tap(find.byTooltip('上传'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();

    // 使用唯一文件名（a_YYYYMMDD_HHMMSS_xxxx.txt）传输
    final snackBarText = tester
        .widget<SnackBar>(find.byType(SnackBar))
        .content
        .toString();
    expect(
      RegExp(
        r'已上传到 /home/user/a_\d{8}_\d{6}_[a-f0-9]{4}\.txt',
      ).hasMatch(snackBarText),
      isTrue,
      reason: 'SnackBar: $snackBarText',
    );
    expect(ssh.sftpClient.openedFiles, hasLength(1));
  });

  testWidgets('有冲突：取消后不传输', (tester) async {
    ssh.sftpClient = FakeSftpClient(entriesByPath: {'/home/user/a.txt': []});
    await pumpScreen(tester);
    picker.filesToReturn = [
      FakePlatformFile('a.txt', content: [9]),
    ];

    await tester.tap(find.byTooltip('上传'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('上传已取消'), findsOneWidget);
    expect(ssh.sftpClient.openedFiles, isEmpty);
  });

  testWidgets('传输中：显示进度面板和取消按钮', (tester) async {
    await pumpScreen(tester);
    final controlled = ControlledPlatformFile('big.bin');
    picker.filesToReturn = [controlled];

    await tester.tap(find.byTooltip('上传'));
    // 进度面板中的 CircularProgressIndicator 是无限循环动画，因此
    // 不用 pumpAndSettle 而用 pump 手动推进。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // 在传输被挂起的期间显示进度面板和取消入口
    expect(find.text('全部取消'), findsOneWidget);
    expect(find.text('big.bin'), findsOneWidget);

    // 关闭挂起的流后会按正常传输结束
    // （取消信号传递的异步流程本身已在 provider 测试中验证）
    controlled.controller.add(Uint8List.fromList(List.filled(10, 1)));
    await controlled.controller.close();
    await tester.pumpAndSettle();

    expect(ssh.sftpClient.openedFiles.single.content, hasLength(10));
    expect(find.text('已上传到 /home/user/big.bin'), findsOneWidget);
    // 完成后传输进度面板消失
    expect(find.text('全部取消'), findsNothing);
  });
}
