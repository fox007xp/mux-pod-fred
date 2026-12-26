import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_ext.dart';
import '../../services/sftp/file_entry.dart';
import '../../services/sftp/transfer_format.dart';
import '../../services/sftp/transfer_progress.dart';

/// 显示单次传输进度的行组件（标签 + 进度条 + 字节数 + 速度 + 取消按钮）。
///
/// #40（下载）与 #41（上传）共用的基础进度 UI 组件。
/// 批量汇总信息（n/total、并发 i/N）由各业务模块叠加在本行组件之上。
class TransferProgressRow extends StatelessWidget {
  final TransferProgress progress;
  final String? label;
  final VoidCallback? onCancel;

  const TransferProgressRow({
    super.key,
    required this.progress,
    this.label,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final fraction = progress.fraction;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              if (onCancel != null)
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: l10n.fileTransferCancel,
                  onPressed: onCancel,
                ),
            ],
          ),
          const SizedBox(height: 6),
          // fraction 为 null（大小未知）时传 value: null 显示不确定进度（C-12，沿用 image_transfer_button 的做法）。
          LinearProgressIndicator(
            value: fraction,
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  _formatBytesLabel(l10n),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Text(
                l10n.fileTransferSpeed(
                  formatTransferSpeed(progress.bytesPerSec),
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 生成字节数显示文本（`done / total`；大小未知时仅显示 done）。
  ///
  /// 不重复实现字节格式化函数，统一复用 `FileEntry.formattedSize`
  /// （职责分离：`transfer_format.dart` 专管速度）。形如「4 / 10 MB」的文本使用
  /// l10n 的 `fileTransferOf({done},{total})` 生成。
  String _formatBytesLabel(AppLocalizations l10n) {
    final done = _formatBytes(progress.doneBytes);
    if (progress.totalBytes <= 0) return done;
    final total = _formatBytes(progress.totalBytes);
    return l10n.fileTransferOf(done, total);
  }

  String _formatBytes(int bytes) {
    // 为复用 FileEntry.formattedSize，构造仅携带 size 的临时 FileEntry 对象。
    return FileEntry(
      name: '',
      fullPath: '',
      isDirectory: false,
      size: bytes,
    ).formattedSize;
  }
}
