import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../providers/download_provider.dart';
import '../../../services/sftp/transfer_progress.dart';
import '../../../theme/design_colors.dart';
import '../../../widgets/file_transfer/transfer_progress_row.dart';

/// 显示下载进度弹窗。
///
/// - 头部：整体进度（`fraction`，大小未知时显示不确定进度）+ 条目计数（已处理 n / 总数）
///   + 全体速度（`state.speedLabel`）。
/// - 每个条目使用基础组件 [TransferProgressRow]（标签、进度条、字节数、速度、取消按钮）。
/// 失败条目附红字错误说明，跳过项标注「已跳过」。
/// - 弹窗级取消按钮 → `downloadProvider.cancel()`。
/// - 当 phase 从 downloading 变为其它状态（completed / cancelled / error）时自动关闭。
/// - 关闭弹窗后传输仍继续（downloadProvider 非 AutoDispose；结果通知由
/// terminal_screen 常驻的 SnackBar 负责）。
Future<void> showTransferProgressSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetContext) => const _TransferProgressSheet(),
  );
}

class _TransferProgressSheet extends ConsumerWidget {
  const _TransferProgressSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadProvider);

    // 传输结束（completed / cancelled / error）时自动关闭弹窗。
    // 放在 post-frame 执行以避免在 build 期间 pop，并防止 already-mounted 报错。
    if (state.phase == DownloadPhase.completed ||
        state.phase == DownloadPhase.cancelled ||
        state.phase == DownloadPhase.error) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }

    final l10n = context.l10n;
    final total = state.items.length;
    final done = state.completedCount + state.failedCount + state.skippedCount;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 拖拽把手
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            // 头部：标题 + 条目计数 + 整体速度
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      // exporting 期间（等待单文件另存为）替换标题文案
                      // （实际使用 fileDownloadExporting 键、M3）。
                      state.phase == DownloadPhase.exporting
                          ? l10n.fileDownloadExporting
                          : l10n.fileDownload,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    l10n.fileTransferOf('$done', '$total'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 整体进度（fraction 为 null 即大小未知时显示不确定进度）
                  LinearProgressIndicator(
                    value: state.fraction,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 6),
                  // 全体速度
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      state.speedLabel,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            // 条目列表（使用基础组件 TransferProgressRow）
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: state.items.length,
                itemBuilder: (context, index) {
                  final item = state.items[index];
                  return _buildItemRow(context, item);
                },
              ),
            ),
            const Divider(height: 1),
            // 弹窗级取消按钮
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: OutlinedButton.icon(
                onPressed: () {
                  ref.read(downloadProvider.notifier).cancel();
                },
                icon: const Icon(Icons.close, size: 18),
                label: Text(l10n.fileTransferCancel),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemRow(BuildContext context, DownloadItemState item) {
    final l10n = context.l10n;

    Widget row = TransferProgressRow(
      progress: TransferProgress(
        doneBytes: item.bytesReceived,
        totalBytes: item.totalBytes,
      ),
      label: item.isSkipped
          ? '${item.name}（${l10n.fileSkipAction}）'
          : item.name,
    );

    // 失败条目：附加红色错误文字（错误标红、L2-2）。
    if (item.isError) {
      row = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              item.errorMessage ?? l10n.fileDownloadError,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: DesignColors.error, fontSize: 12),
            ),
          ),
        ],
      );
    }
    return row;
  }
}
