import '../services/background/transfer_activity.dart';
import 'dart:async';

import 'package:dartssh2/dartssh2.dart' show SftpClient;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/sftp/sftp_service.dart';
import '../services/sftp/transfer_progress.dart';
import '../services/ssh/ssh_connection_state.dart';
import 'settings_provider.dart';
import 'ssh_provider.dart';

/// 文件传输（#41，由 SFTP 浏览器页发起）的阶段。
enum FileTransferPhase {
  /// 空闲中（无传输）
  idle,

  /// 冲突确认中（prepare 完成，等待 UI 弹窗确认处理方案）
  confirming,

  /// 传输中（并发执行，并发数受设置上限约束）
  uploading,

  /// 全部文件已确定结果（成功/部分失败通过 items 表达）
  completed,

  /// 被用户取消而中止
  cancelled,

  /// 准备阶段错误（例如 SSH 未连接）
  error,
}

/// 单个文件的传输状态。
enum FileTransferItemStatus { pending, uploading, done, failed, skipped }

/// 冲突确认对话框（基础组件 showOverwriteConfirmDialog）的结果。
enum ConflictResolution {
  /// 未解决（UI 确认前）
  none,

  /// 覆盖
  overwrite,

  /// 自动重命名
  rename,
}

/// 单个传输目标文件的状态（不可变，通过 copyWith 更新）。
class FileTransferItem {
  /// 本地显示名（原文件名，保留多字节字符）。
  final String fileName;

  /// 预先获取的文件总字节数。
  final int totalBytes;

  /// prepare 时远程目标目录是否已存在同名文件。
  final bool conflict;

  /// UI 最终确定的冲突解决方式。
  final ConflictResolution resolution;

  /// 転送状態。
  final FileTransferItemStatus status;

  /// 最新进度（uploading 期间有效）。
  final TransferProgress? progress;

  /// 已确定的远端目标路径（成功时有效）。
  final String? remotePath;

  /// 失敗理由（failed 時）。
  final Object? error;

  const FileTransferItem({
    required this.fileName,
    required this.totalBytes,
    this.conflict = false,
    this.resolution = ConflictResolution.none,
    this.status = FileTransferItemStatus.pending,
    this.progress,
    this.remotePath,
    this.error,
  });

  bool get isSettled =>
      status == FileTransferItemStatus.done ||
      status == FileTransferItemStatus.failed ||
      status == FileTransferItemStatus.skipped;

  FileTransferItem copyWith({
    ConflictResolution? resolution,
    FileTransferItemStatus? status,
    TransferProgress? progress,
    String? remotePath,
    Object? error,
  }) {
    return FileTransferItem(
      fileName: fileName,
      totalBytes: totalBytes,
      conflict: conflict,
      resolution: resolution ?? this.resolution,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      remotePath: remotePath ?? this.remotePath,
      error: error ?? this.error,
    );
  }
}

/// 文件传输的整体状态。
class FileTransferState {
  final FileTransferPhase phase;
  final List<FileTransferItem> items;

  /// 目标目录（SFTP 浏览器当前浏览的路径）。
  final String? remoteDir;

  /// 准备错误类型（error 时用于 UI 做 l10n 映射的结构化标识）。
  final String? errorMessage;

  const FileTransferState({
    this.phase = FileTransferPhase.idle,
    this.items = const [],
    this.remoteDir,
    this.errorMessage,
  });

  /// 已确定结果（成功/失败/跳过）的文件数。
  int get settledCount => items.where((item) => item.isSettled).length;

  /// 成功的文件数。
  int get doneCount =>
      items.where((item) => item.status == FileTransferItemStatus.done).length;

  /// 冲突尚未解决（需要确认）的条目索引列表。
  List<int> get conflictIndexes => [
    for (var i = 0; i < items.length; i++)
      if (items[i].conflict &&
          items[i].resolution == ConflictResolution.none &&
          items[i].status == FileTransferItemStatus.pending)
        i,
  ];

  bool get hasConflicts => conflictIndexes.isNotEmpty;

  FileTransferState copyWith({
    FileTransferPhase? phase,
    List<FileTransferItem>? items,
    String? remoteDir,
    String? errorMessage,
  }) {
    return FileTransferState(
      phase: phase ?? this.phase,
      items: items ?? this.items,
      remoteDir: remoteDir ?? this.remoteDir,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// 管理通用文件传输的 Notifier（#41）。
///
/// 与现有的图片传输（ImageTransferNotifier / #29）相互独立、并存。
/// UI（FileBrowserScreen）按 prepare →（如有冲突，用基础组件
/// showOverwriteConfirmDialog 确认后调用 setConflictResolution）→ start 的顺序使用。
class FileTransferNotifier extends Notifier<FileTransferState> {
  final _sftpService = SftpService();

  /// prepare 接收到的本地文件列表（在 start 时消费）。
  List<PlatformFile> _pendingFiles = [];

  /// 每个文件的取消令牌（在 start 时生成）。
  final List<TransferCancelToken> _cancelTokens = [];

  /// 整体取消令牌（供 cancelAll / SSH 断连使用）。
  TransferCancelToken? _globalToken;

  StreamSubscription? _connectionSub;

  @override
  FileTransferState build() {
    ref.onDispose(() {
      _connectionSub?.cancel();
      _globalToken?.cancel();
    });
    return const FileTransferState();
  }

  /// 准备选中的文件并检测与远端目标目录的同名冲突。
  ///
  /// 成功后进入 phase=confirming（若无冲突 UI 可立即调用 start）。
  Future<void> prepare({
    required List<PlatformFile> files,
    required String remoteDir,
  }) async {
    if (files.isEmpty) {
      return;
    }

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = state.copyWith(
        phase: FileTransferPhase.error,
        errorMessage: 'ssh-not-available',
      );
      return;
    }

    final sftp = await sshClient.openSftp();

    final items = <FileTransferItem>[];
    for (final file in files) {
      final size = await file.length();
      final remotePath = SftpService.safeRemotePath(remoteDir, file.name);
      final exists = await SftpService.remoteFileExists(sftp, remotePath);
      items.add(
        FileTransferItem(
          fileName: file.name,
          totalBytes: size,
          conflict: exists,
        ),
      );
    }

    _pendingFiles = List.of(files);
    state = FileTransferState(
      phase: FileTransferPhase.confirming,
      items: items,
      remoteDir: remoteDir,
    );
  }

  /// 记录冲突确认对话框的结果（由 UI 调用）。
  void setConflictResolution(int index, ConflictResolution resolution) {
    if (index < 0 || index >= state.items.length) return;
    final items = List<FileTransferItem>.of(state.items);
    items[index] = items[index].copyWith(resolution: resolution);
    state = state.copyWith(items: items);
  }

  /// 开始传输（并发数取设置值，限制在 1..8）。
  Future<void> start() => TransferActivity.shared.run(_start);

  Future<void> _start() async {
    if (state.phase != FileTransferPhase.confirming) return;

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = state.copyWith(
        phase: FileTransferPhase.error,
        errorMessage: 'ssh-not-available',
      );
      return;
    }
    final sftp = await sshClient.openSftp();

    final settings = ref.read(settingsProvider);
    final remoteDir = state.remoteDir!;
    final files = List.of(_pendingFiles);
    final initialItems = List<FileTransferItem>.of(state.items);

    // 最终文件名确定规则：
    // - 无冲突 → 保持原名
    // - 冲突 + overwrite → 原名（truncate 覆盖）
    // - 冲突 + rename / 设置 autoRename → generateUniqueName
    // - 冲突 + none（仍处于 prompt 未确认就调用 start）→ 保守按跳过处理
    // ※ 批次内重复文件名会对后续项自动重命名，防止误覆盖
    final claimedNames = <String>{};
    final finalNames = <String>[];
    var items = List<FileTransferItem>.of(initialItems);
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      var name = item.fileName;
      var status = FileTransferItemStatus.pending;
      if (item.conflict) {
        switch (item.resolution) {
          case ConflictResolution.overwrite:
            name = item.fileName;
          case ConflictResolution.rename:
            name = SftpService.generateUniqueName(item.fileName);
          case ConflictResolution.none:
            if (settings.uploadConflictPolicy ==
                TransferConflictPolicy.autoRename) {
              name = SftpService.generateUniqueName(item.fileName);
            } else {
              // 未经确认就启动的冲突项按保守策略处理（跳过）。
              status = FileTransferItemStatus.skipped;
            }
        }
      }
      while (claimedNames.contains(name) &&
          status == FileTransferItemStatus.pending) {
        name = SftpService.generateUniqueName(name);
      }
      claimedNames.add(name);
      finalNames.add(name);
      if (status != items[i].status) {
        items[i] = items[i].copyWith(status: status);
      }
    }

    _globalToken = TransferCancelToken();
    _cancelTokens
      ..clear()
      ..addAll(List.generate(items.length, (_) => TransferCancelToken()));

    state = state.copyWith(phase: FileTransferPhase.uploading, items: items);

    // SSH 断连监控（与 image_transfer / file_browser 相同的模式）。
    _connectionSub?.cancel();
    _connectionSub = sshClient.connectionStateStream.listen((connState) {
      if (connState == SshConnectionState.disconnected ||
          connState == SshConnectionState.error) {
        if (state.phase == FileTransferPhase.uploading) {
          _globalToken?.cancel();
        }
      }
    });

    try {
      final queue = <int>[
        for (var i = 0; i < items.length; i++)
          if (items[i].status == FileTransferItemStatus.pending) i,
      ];
      final concurrency = settings.uploadConcurrency.clamp(1, 8);
      final workerCount = concurrency > queue.length
          ? queue.length
          : concurrency;

      Future<void> worker() async {
        while (queue.isNotEmpty) {
          if (_globalToken?.isCancelled ?? false) return;
          final index = queue.removeAt(0);
          await _uploadOne(
            sftp: sftp,
            remoteDir: remoteDir,
            finalName: finalNames[index],
            file: files[index],
            totalBytes: initialItems[index].totalBytes,
            index: index,
            cancelToken: _cancelTokens[index],
            globalToken: _globalToken!,
            chunkSize: settings.uploadChunkKb * 1024,
          );
        }
      }

      await Future.wait(List.generate(workerCount, (_) => worker()));
    } finally {
      _connectionSub?.cancel();
      _connectionSub = null;
    }

    // 整体完成（未完成的项目按跳过处理；若整体取消则置 cancelled）。
    items = List.of(state.items);
    for (var i = 0; i < items.length; i++) {
      if (items[i].status == FileTransferItemStatus.pending ||
          items[i].status == FileTransferItemStatus.uploading) {
        items[i] = items[i].copyWith(status: FileTransferItemStatus.skipped);
      }
    }
    final cancelled = _globalToken?.isCancelled ?? false;
    state = state.copyWith(
      phase: cancelled
          ? FileTransferPhase.cancelled
          : FileTransferPhase.completed,
      items: items,
    );
  }

  Future<void> _uploadOne({
    required SftpClient sftp,
    required String remoteDir,
    required String finalName,
    required PlatformFile file,
    required int totalBytes,
    required int index,
    required TransferCancelToken cancelToken,
    required TransferCancelToken globalToken,
    required int chunkSize,
  }) async {
    _updateItem(
      index,
      (item) => item.copyWith(status: FileTransferItemStatus.uploading),
    );
    try {
      final result = await _sftpService.uploadStream(
        sftp: sftp,
        remoteDir: remoteDir,
        filename: finalName,
        source: file.readAsByteStream(),
        totalBytes: totalBytes,
        chunkSize: chunkSize,
        cancelToken: _CombinedCancelToken(globalToken, cancelToken),
        onProgress: (progress) =>
            _updateItem(index, (item) => item.copyWith(progress: progress)),
      );
      _updateItem(
        index,
        (item) => item.copyWith(
          status: FileTransferItemStatus.done,
          remotePath: result.remotePath,
        ),
      );
    } on TransferCancelledException {
      _updateItem(
        index,
        (item) => item.copyWith(status: FileTransferItemStatus.skipped),
      );
    } catch (e) {
      _updateItem(
        index,
        (item) =>
            item.copyWith(status: FileTransferItemStatus.failed, error: e),
      );
    }
  }

  void _updateItem(
    int index,
    FileTransferItem Function(FileTransferItem) transform,
  ) {
    if (index < 0 || index >= state.items.length) return;
    final items = List<FileTransferItem>.of(state.items);
    items[index] = transform(items[index]);
    state = state.copyWith(items: items);
  }

  /// 取消所有文件的传输（部分文件由服务侧删除）。
  void cancelAll() {
    _globalToken?.cancel();
    for (final token in _cancelTokens) {
      token.cancel();
    }
  }

  /// 仅取消指定文件的传输。
  void cancelFile(int index) {
    if (index < 0 || index >= _cancelTokens.length) return;
    _cancelTokens[index].cancel();
  }

  /// 重置状态（用于完成/取消/出错之后）。
  void reset() {
    _globalToken?.cancel();
    _connectionSub?.cancel();
    _connectionSub = null;
    _pendingFiles = [];
    _cancelTokens.clear();
    state = const FileTransferState();
  }
}

/// 任一条件（整体取消或单文件取消）触发即中止的组合取消令牌。
class _CombinedCancelToken extends TransferCancelToken {
  final TransferCancelToken global;
  final TransferCancelToken individual;

  _CombinedCancelToken(this.global, this.individual);

  @override
  bool get isCancelled => global.isCancelled || individual.isCancelled;

  @override
  void cancel() => individual.cancel();
}

/// 文件传输 provider。
final fileTransferProvider =
    NotifierProvider<FileTransferNotifier, FileTransferState>(
      FileTransferNotifier.new,
    );
