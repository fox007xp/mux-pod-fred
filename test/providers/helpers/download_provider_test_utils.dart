// download provider 测试共享的 fake 与作用域工具。
//
// 汇总从 download_provider_test.dart 抽取出的公共测试组件（P5）。
// 将带 `_` 前缀的私有名称改为公开名（BRIEF 5 项，禁止共享私有成员）。
import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/services/background/foreground_task_service.dart';
import 'package:flutter_muxpod/services/download/download_destination.dart';
import 'package:flutter_muxpod/services/download/file_destination.dart';
import 'package:flutter_muxpod/services/download/save_as_exporter.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

import '../../helpers/fake_settings_notifier.dart';
import '../../helpers/fake_sftp_client.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';

// 重新导出测试主体直接引用的 fake 类型（避免重复定义，统一维护一份）。
export '../../helpers/fake_ssh_client.dart' show FakeSshClient;
export '../../helpers/fake_ssh_foreground_task_service.dart'
    show FakeSshForegroundTaskService;
export '../../helpers/fake_save_as_exporter.dart' show FakeSaveAsExporter;

/// `openSftp()` 抛异常的客户端（用于 MEDIUM#2 回归测试）。
class OpenSftpFailingSshClient extends FakeSshClient {
  @override
  Future<SftpClient> openSftp() async {
    throw SshConnectionError('sftp unavailable');
  }
}

/// 继承 [FakeSftpClient] 的下载测试用客户端。
///
/// - `stat`：[failStatFor] 中的路径抛异常（复现大小未知），在 contentsByPath
///   返回实际大小。
/// - `open`：[failOpenFor] 中的路径抛异常（复现单条目失败），其余
///   返回带 [emitChunkSize] / [beforeEmit] 的 [FakeSftpFile]。
class TestSftpClient extends FakeSftpClient {
  TestSftpClient({
    required super.contentsByPath,
    this.emitChunkSize,
    this.beforeEmit,
    this.failOpenFor = const {},
    this.failStatFor = const {},
  });

  final int? emitChunkSize;
  final Future<void> Function(int chunkIndex)? beforeEmit;
  final Set<String> failOpenFor;
  final Set<String> failStatFor;

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    if (failStatFor.contains(path)) {
      throw SftpStatusError(SftpStatusCode.noSuchFile, 'No such file');
    }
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
    if (failOpenFor.contains(path)) {
      throw SftpStatusError(SftpStatusCode.failure, 'open boom');
    }
    return FakeSftpFile(
      this,
      contentsByPath[path] ?? Uint8List(0),
      emitChunkSize: emitChunkSize,
      beforeEmit: beforeEmit,
    );
  }
}

/// 基于真实目录的 [DownloadDestination] 测试 fake。
///
/// - 用 List **记录 `exists` / `open` 的调用**（用于预扫描、
///   用于验证 overwrite 标志和 dispose 次数）。
/// - `open` 委托给真实 [FileDestination]，实际写入设备文件
///   （沿用现有测试「用真实 IO 校验已写入文件」的风格）。
/// - 设置 `openError` 时 `open()` 抛出异常（复现写入开始失败）。
class FakeDownloadDestination implements DownloadDestination {
  FakeDownloadDestination(this.directoryPath);

  final String directoryPath;

  /// `exists(name)` 的调用记录（按预扫描顺序）。
  final List<String> existsCalls = [];

  /// `open(name, overwrite:)` 的调用记录（`(name, overwrite)` 元组）。
  final List<(String, bool)> openCalls = [];

  /// open() 抛出的异常（未设置时委托给真实 FileDestination）。
  Object? openError;

  /// 记录 dispose() 是否被调用（用于验证队列结束或 reset() 时只释放一次）。
  bool disposeCalled = false;

  @override
  Future<bool> exists(String name) async {
    existsCalls.add(name);
    return File('$directoryPath/$name').exists();
  }

  @override
  Future<DownloadSink> open(String name, {required bool overwrite}) async {
    openCalls.add((name, overwrite));
    if (openError != null) throw openError!;
    return FileDestination(directoryPath).open(name, overwrite: overwrite);
  }

  @override
  Future<void> dispose() async {
    disposeCalled = true;
  }
}

/// 可挂起 export 结果的 [SaveAsExporter] 测试 fake（用于 M3 观察）。
///
/// [started] 在 [export] 被调用时即完成，[result] 在 [release] 完成前
/// 不立即返回（便于观察导出进行中的 phase 与进度通知）。
class GatedSaveAsExporter implements SaveAsExporter {
  GatedSaveAsExporter({
    required this.result,
    required this.started,
    required this.release,
  });

  final String? result;
  final Completer<void> started;
  final Completer<void> release;
  final List<String> calls = [];

  @override
  Future<String?> export(String sourceFilePath) async {
    calls.add(sourceFilePath);
    started.complete();
    await release.future;
    return result;
  }
}

FileEntry entry(String fullPath, {int? size = 123}) => FileEntry(
  name: fullPath.split('/').last,
  fullPath: fullPath,
  isDirectory: false,
  size: size,
);

/// 管理 path_provider 平台通道与 tmp/appTmp 目录的测试作用域。
///
/// 在每个测试文件的 `main()` 中创建并注册到 `setUp`/`tearDown`。
/// 测试主体依赖 `late Directory tmp; late String appTmp;`（定义在 main 作用域下）
/// 直接读取重新赋值后的变量（变量引用方式，critique §2-3）。
class DownloadProviderTmpScope {
  static const _pathProviderChannel = MethodChannel(
    'plugins.flutter.io/path_provider',
  );

  late Directory tmp;

  /// startSingleTmpDownload 从 `getTemporaryDirectory()` 获得的临时目录。
  late String appTmp;

  void setUp() {
    tmp = Directory.systemTemp.createTempSync('download_provider_test_');
    appTmp = '${tmp.path}/app_tmp';
    // 为单文件（先下临时目录再另存）流程 mock 所需的 getTemporaryDirectory。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (call) async {
          if (call.method == 'getTemporaryDirectory') return appTmp;
          return null;
        });
  }

  void tearDown() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 清理阶段的删除失败不属于测试断言范围。
    }
  }
}

/// override 了 downloadProvider 的新 [ProviderContainer]。
ProviderContainer makeDownloadProviderContainer({
  required FakeSshClient sshClient,
  DateTime Function()? clock,
  TransferNotificationService? notificationService,
  SaveAsExporter? exporter,
}) {
  return ProviderContainer(
    overrides: [
      sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
      settingsProvider.overrideWith(FakeSettingsNotifier.new),
      if (clock != null || notificationService != null || exporter != null)
        downloadProvider.overrideWith(
          () => DownloadNotifier(
            clock: clock,
            notificationService: notificationService,
            exporter: exporter,
          ),
        ),
    ],
  );
}
