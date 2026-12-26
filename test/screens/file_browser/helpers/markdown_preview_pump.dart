import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/markdown_preview_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/markdown_preview_screen.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';

import '../../../helpers/fake_sftp_client.dart';
import '../../../helpers/fake_ssh_client.dart';
import '../../../helpers/fake_ssh_notifier.dart';

// P5：MarkdownPreviewScreen 测试的 pump 辅助函数与 fake（不含 main()）。

/// 1x1 透明 PNG（供 Image.memory 解码验证的真实最小字节）。
final Uint8List kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// 记录 open 调用路径的 FakeSftpClient（用于校验 SFTP 读取范围）。
class RecordingSftpClient extends FakeSftpClient {
  final List<String> openedPaths = [];

  RecordingSftpClient({super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    openedPaths.add(path);
    return super.open(path, mode: mode);
  }
}

/// 支持从 open 失败切换为成功的 FakeSftpClient（供重试测试使用）。

class FlakySftpClient extends FakeSftpClient {
  bool failOpen = true;

  FlakySftpClient({super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    if (failOpen) throw Exception('sftp io failure');
    return super.open(path, mode: mode);
  }
}

/// 用于验证界面层 load 调用次数的桩 Notifier（供 H-3 测试）。
class FakeMarkdownPreviewNotifier extends MarkdownPreviewNotifier {
  FakeMarkdownPreviewNotifier(this._initial);

  final MarkdownPreviewState _initial;
  int loadCalls = 0;

  /// 最后一次 load 传入的大小上限（未传时为默认的 [maxPreviewBytes]）。
  int? lastMaxBytes;

  @override
  MarkdownPreviewState build() => _initial;

  @override
  Future<void> load({
    required String connectionId,
    required FileEntry entry,
    int maxBytes = maxPreviewBytes,
  }) async {
    loadCalls++;
    lastMaxBytes = maxBytes;
  }
}

FileEntry mdEntry({int? size, String path = '/home/user/docs/readme.md'}) {
  return FileEntry(
    name: path.split('/').last,
    fullPath: path,
    isDirectory: false,
    size: size,
  );
}

Uint8List bytes(String text) => utf8.encode(text);

/// 通过真实 Provider 挂载界面（SFTP 数据由 [sftpClient] 提供）。
Future<FakeSshClient> pumpScreen(
  WidgetTester tester, {
  FakeSftpClient? sftpClient,
  FileEntry? entry,
  FakeSshClient? sshClient,
}) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final client =
      sshClient ??
      (FakeSshClient()..sftpClient = sftpClient ?? FakeSftpClient());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MarkdownPreviewScreen(
          connectionId: 'conn1',
          entry: entry ?? mdEntry(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return client;
}

/// 用桩 Notifier（override markdownPreviewProvider）挂载界面。
Future<void> pumpScreenWithState(
  WidgetTester tester,
  MarkdownPreviewState state,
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
        markdownPreviewProvider.overrideWith(
          () => FakeMarkdownPreviewNotifier(state),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MarkdownPreviewScreen(connectionId: 'conn1', entry: mdEntry()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
