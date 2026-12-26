import 'package:flutter_muxpod/providers/file_browser_provider.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';

/// FileBrowserScreen 测试用的 [FileBrowserNotifier] 假实现。
///
/// 返回固定的显示条目，不实际访问 SftpBrowserService（listdir 等），
/// 也不调用。`initialize` 是 no-op（避免页面 mount 时解析 CWD）。
class FakeFileBrowserNotifier extends FileBrowserNotifier {
  FakeFileBrowserNotifier({required this.entries});

  final List<FileEntry> entries;

  /// 记录点击跳转（navigateToDirectory）（T15 测试用，不做真实 SFTP）。
  final List<String> navigatedPaths = [];

  @override
  FileBrowserState build() => FileBrowserState(entries: entries);

  @override
  Future<void> initialize(String? paneId) async {
    // no-op: 不需要解析真实目录（只显示固定 entries）。
  }

  @override
  Future<void> navigateToDirectory(String path) async {
    navigatedPaths.add(path);
  }
}
