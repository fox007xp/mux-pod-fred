// ignore_for_file: use_build_context_synchronously

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/file_browser_provider.dart';
import '../../providers/file_transfer_provider.dart';
import '../../services/sftp/overwrite_choice.dart';
import '../../services/sftp/transfer_progress.dart';
import '../../theme/design_colors.dart';
import '../../widgets/dialogs/overwrite_confirm_dialog.dart';
import '../../widgets/file_transfer/transfer_progress_row.dart';

/// 上传流程入口（#41）：file_picker 多选 → 冲突确认 → 并发传输。
///
/// 由 root State 传入 `WidgetRef` 和 `BuildContext`（用于目标目录、完成后的 SnackBar 等
/// 用于刷新列表）作为参数接收。`State.mounted` 的等效存活判断
/// 通过 `context.mounted` 检查（共 4 处）。
Future<void> runFileBrowserUpload(
  BuildContext context,
  WidgetRef ref,
  String remoteDir,
) async {
  final l10n = context.l10n;
  List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(type: FileType.any);
  } catch (_) {
    files = [];
  }
  if (!context.mounted || files.isEmpty) return;

  final notifier = ref.read(fileTransferProvider.notifier);
  await notifier.prepare(files: files, remoteDir: remoteDir);
  if (!context.mounted) return;

  var transferState = ref.read(fileTransferProvider);
  if (transferState.phase == FileTransferPhase.error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.fileUploadSshUnavailable),
        backgroundColor: DesignColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    notifier.reset();
    return;
  }

  // 冲突确认（调用基础层 showOverwriteConfirmDialog，单文件模式）。
  // dismiss(null) 与 cancel 均为整体中止（基础契约 C-8）。
  while (ref.read(fileTransferProvider).hasConflicts) {
    final index = ref.read(fileTransferProvider).conflictIndexes.first;
    final item = ref.read(fileTransferProvider).items[index];
    final result = await showOverwriteConfirmDialog(
      context,
      fileName: item.fileName,
      mode: OverwriteDialogMode.single,
    );
    if (!context.mounted) return;
    if (result == null || result.choice == OverwriteChoice.cancel) {
      notifier.reset();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.fileUploadCancelled),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    notifier.setConflictResolution(
      index,
      result.choice == OverwriteChoice.overwrite
          ? ConflictResolution.overwrite
          : ConflictResolution.rename,
    );
  }

  await notifier.start();
  if (!context.mounted) return;
  transferState = ref.read(fileTransferProvider);

  // 结果反馈提示（附上传目标路径）
  final doneItems = transferState.items
      .where((item) => item.status == FileTransferItemStatus.done)
      .toList();
  final failedCount = transferState.items
      .where((item) => item.status == FileTransferItemStatus.failed)
      .length;
  if (transferState.phase == FileTransferPhase.cancelled) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.fileUploadCancelled),
        behavior: SnackBarBehavior.floating,
      ),
    );
  } else if (doneItems.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.fileUploadAllFailed),
        backgroundColor: DesignColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  } else if (failedCount > 0) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n.fileUploadPartialFailure(
            failedCount,
            transferState.items.length,
          ),
        ),
        backgroundColor: DesignColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  } else if (doneItems.length == 1) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n.fileUploadSuccessSingle(doneItems.first.remotePath ?? ''),
        ),
        backgroundColor: DesignColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  } else {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.fileUploadSuccessMulti(doneItems.length, remoteDir)),
        backgroundColor: DesignColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  if (doneItems.isNotEmpty) {
    // 将已上传完成的文件刷新回列表
    await ref.read(fileBrowserProvider.notifier).refresh();
  }
}

/// 传输中进度面板（上传专用，含 TransferProgressRow 条目行 +
/// 全局计数器）。下载进度另有 showTransferProgressSheet 专用路径。
class FileBrowserUploadPanel extends ConsumerWidget {
  const FileBrowserUploadPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transferState = ref.watch(fileTransferProvider);
    final l10n = context.l10n;
    final activeIndexes = [
      for (var i = 0; i < transferState.items.length; i++)
        if (transferState.items[i].status == FileTransferItemStatus.uploading)
          i,
    ];

    return Material(
      elevation: 2,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.fileUploadCount(
                      transferState.settledCount,
                      transferState.items.length,
                    ),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      ref.read(fileTransferProvider.notifier).cancelAll(),
                  icon: const Icon(Icons.close, size: 16),
                  label: Text(l10n.fileUploadCancelAll),
                ),
              ],
            ),
          ),
          for (final index in activeIndexes)
            TransferProgressRow(
              key: ValueKey('transfer-row-$index'),
              progress:
                  transferState.items[index].progress ??
                  TransferProgress(
                    doneBytes: 0,
                    totalBytes: transferState.items[index].totalBytes,
                  ),
              label: transferState.items[index].fileName,
              onCancel: () =>
                  ref.read(fileTransferProvider.notifier).cancelFile(index),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
