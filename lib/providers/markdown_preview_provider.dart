import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n_lookup.dart';
import '../services/sftp/file_entry.dart';
import '../services/sftp/preview_too_large_exception.dart';
import '../services/sftp/sftp_browser_service.dart';
import '../services/ssh/ssh_client.dart';

import 'ssh_provider.dart';

/// Markdown 预览大小上限（20MB、约定#1 确定值）。
///
/// 跳转前的 [FileEntry.size] 检查和 open 之后的 stat 检查都用它。
/// 实际内存保护由 [SftpBrowserService.readFileAsBytes] 的
/// `readBytes(length: maxBytes + 1)` 保证。
const int maxPreviewBytes = 20 * 1024 * 1024;

/// Markdown 预览页面的状态
///
/// content 只在预览页面存续期间持有，不持久化（L2-3）。
/// size 是传给 [mdFileTooLargeMessage] 的 MB 文案（实际大小向上取整、LOW-1）。
class MarkdownPreviewState {
  final String path;
  final String content;
  final bool isLoading;
  final String? error;
  final bool isTooLarge;
  final bool isBinary;
  final bool isTruncated;
  final int? size;

  const MarkdownPreviewState({
    this.path = '',
    this.content = '',
    this.isLoading = false,
    this.error,
    this.isTooLarge = false,
    this.isBinary = false,
    this.isTruncated = false,
    this.size,
  });

  MarkdownPreviewState copyWith({
    String? path,
    String? content,
    bool? isLoading,
    String? error,
    bool? isTooLarge,
    bool? isBinary,
    bool? isTruncated,
    int? size,
  }) {
    return MarkdownPreviewState(
      path: path ?? this.path,
      content: content ?? this.content,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      isTooLarge: isTooLarge ?? this.isTooLarge,
      isBinary: isBinary ?? this.isBinary,
      isTruncated: isTruncated ?? this.isTruncated,
      size: size ?? this.size,
    );
  }
}

/// 管理 Markdown 预览的 Notifier
///
/// 使用 [Notifier]，关闭预览页面后自动销毁
/// （在 [markdownPreviewProvider] 里指定 `isAutoDispose: true`）。
/// [load] 假定由页面侧（首次 ref.watch 建立后立即）调用（H-3）。
/// 不在 Provider 内部自行启动。
class MarkdownPreviewNotifier extends Notifier<MarkdownPreviewState> {
  /// 并发防护用的版本号（丢弃旧请求的结果）
  int _readVersion = 0;

  /// SSH 连接状态监听
  StreamSubscription<SshConnectionState>? _connectionSub;

  @override
  MarkdownPreviewState build() {
    ref.onDispose(() {
      _connectionSub?.cancel();
    });
    return const MarkdownPreviewState();
  }

  /// 读取 Markdown 文件
  ///
  /// 流程（§L3 图1）：跳转前大小检查（[FileEntry.size]、>20MB 时
  /// 不读取直接拒绝）→ openSftp → [SftpBrowserService.readFileAsBytes]
  /// （[maxPreviewBytes] 上限）→ 二进制检测（二进制不 decode）→
  /// 仅文本走 `utf8.decode(allowMalformed: true)`。
  /// 失败不 throw，体现在 state.error 上。
  ///
  /// [maxBytes] 是本次读取的大小上限，默认 [maxPreviewBytes]（20MB）。
  /// 文本预览传入更小的上限，同一套读取路径对两个预览都适用。
  Future<void> load({
    required String connectionId,
    required FileEntry entry,
    int maxBytes = maxPreviewBytes,
  }) async {
    final version = ++_readVersion;
    state = MarkdownPreviewState(path: entry.fullPath, isLoading: true);

    // 跳转前大小检查（浏览器列表的汇报值、仅供参考、约定#1）。
    // 超限时不动 SFTP（H-3）。
    final entrySize = entry.size;
    if (entrySize != null && entrySize > maxBytes) {
      state = MarkdownPreviewState(
        path: entry.fullPath,
        isTooLarge: true,
        size: _toMb(entrySize),
      );
      return;
    }

    try {
      final sshClient = _getSshClient();
      _startConnectionMonitoring(sshClient);
      final sftp = await sshClient.openSftp();

      final result = await SftpBrowserService.readFileAsBytes(
        sftp,
        entry.fullPath,
        maxBytes: maxBytes,
      );

      // 并发防护：丢弃旧请求的结果
      if (version != _readVersion) return;

      if (SftpBrowserService.isLikelyBinary(result.bytes)) {
        // 二进制判定：不当作 Markdown 读取，只显示（约定#1）
        state = MarkdownPreviewState(
          path: entry.fullPath,
          isBinary: true,
          isTruncated: result.isTruncated,
          size: _toMbOrNull(entrySize),
        );
        return;
      }

      state = MarkdownPreviewState(
        path: entry.fullPath,
        content: utf8.decode(result.bytes, allowMalformed: true),
        isTruncated: result.isTruncated,
        size: _toMbOrNull(entrySize),
      );
    } on PreviewTooLargeException catch (e) {
      if (version != _readVersion) return;
      // stat 超限（读取前、约定#1）：拒绝并告警
      state = MarkdownPreviewState(
        path: entry.fullPath,
        isTooLarge: true,
        size: e.size == null ? null : _toMb(e.size!),
      );
    } catch (e) {
      if (version != _readVersion) return;
      state = MarkdownPreviewState(
        path: entry.fullPath,
        error: lookupL10n().mdLoadFailed(readableErrorText(e) ?? '$e'),
      );
    }
  }

  // --- Private methods ---

  SshClient _getSshClient() {
    final client = ref.read(sshProvider.notifier).client;
    if (client == null || !client.isConnected) {
      throw StateError(lookupL10n().termSshNotAvailable);
    }
    return client;
  }

  void _startConnectionMonitoring(SshClient client) {
    _connectionSub?.cancel();
    _connectionSub = client.connectionStateStream.listen((connState) {
      if (connState == SshConnectionState.disconnected ||
          connState == SshConnectionState.error) {
        state = state.copyWith(error: lookupL10n().mdSshLost, isLoading: false);
      }
    });
  }

  /// 把字节数换算成 MB（向上取整、显示实际大小、对应 LOW-1）。
  int _toMb(int bytes) => (bytes / (1024 * 1024)).ceil();

  int? _toMbOrNull(int? bytes) => bytes == null ? null : _toMb(bytes);
}

/// Markdown 预览 Provider
///
/// riverpod 3 里 autoDispose 已并入 Notifier，
/// 用 `isAutoDispose: true` 实现页面销毁时自动销毁（执行 onDispose）。
final markdownPreviewProvider =
    NotifierProvider<MarkdownPreviewNotifier, MarkdownPreviewState>(
      MarkdownPreviewNotifier.new,
      isAutoDispose: true,
    );
