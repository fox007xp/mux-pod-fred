import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';
import '../../services/sftp/overwrite_choice.dart';

/// 覆盖确认对话框的结果。
///
/// [choice] 是用户选中的 [OverwriteChoice]。
/// 仅在批量模式下勾选了「应用到所有文件」时 [applyToAll] 才为 true。
///
/// 调用约定：
/// - 可空：[showOverwriteConfirmDialog] 返回值可能为 null
///   （点击遮罩或返回键关闭弹窗 = 中止操作）。
/// - 失败处理：不抛异常，通过结果对象返回。
/// - 同步/异步：异步。
/// - 副作用：仅展示对话框。应用用户选择（执行覆盖/重命名等）由调用方负责（#40/#41）。
class OverwriteConfirmResult {
  const OverwriteConfirmResult({required this.choice, this.applyToAll = false});

  final OverwriteChoice choice;

  /// 批量模式下是否勾选了「应用到所有文件」。
  ///
  /// 约定 C-8：applyToAll 表示把所选 choice **应用到后续全部同名冲突**
  ///（skip + applyToAll = 跳过之后所有冲突继续传输；
  ///   rename + applyToAll = 后续冲突全部自动重命名）。
  final bool applyToAll;
}

/// 展示覆盖确认对话框的辅助函数。
///
/// 沿用 `lib/screens/settings/pickers/clear_host_keys_confirmation.dart` 中的
/// 辅助函数写法（`showDialog<T>` + AlertDialog + context.l10n）。
///
/// 显示的选项由 [mode] 决定：
/// - [OverwriteDialogMode.batch]（#40 用）：覆盖 / 重命名 / 跳过，且当 [showApplyToAll]
///   为 true 时附带「应用到所有文件」复选框。
/// - [OverwriteDialogMode.single]（#41 用）：覆盖 / 重命名 / 取消。
///
/// 调用约定：
/// - 返回值：明确选择时返回 [OverwriteConfirmResult]；被关闭（遮罩/返回键）时返回 **null**。
///   null 表示中止操作（批量模式中止整批；单个模式等同取消，约定 C-8）。
/// - 副作用：仅展示对话框，应用选择结果由调用方负责。
Future<OverwriteConfirmResult?> showOverwriteConfirmDialog(
  BuildContext context, {
  required String fileName,
  OverwriteDialogMode mode = OverwriteDialogMode.single,
  bool showApplyToAll = false,
}) {
  final l10n = context.l10n;
  final isBatch = mode == OverwriteDialogMode.batch;
  var applyToAll = false;

  return showDialog<OverwriteConfirmResult>(
    context: context,
    builder: (dialogContext) {
      // 批量模式的「应用到所有文件」复选框状态由 StatefulBuilder 管理。
      return StatefulBuilder(
        builder: (dialogContext, setState) {
          return AlertDialog(
            title: Text(l10n.fileOverwriteTitle),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 过长的文件名用省略号截断（OQ6）
                  Text(
                    fileName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(dialogContext).textTheme.bodyMedium,
                  ),
                  if (isBatch && showApplyToAll) ...[
                    const SizedBox(height: 12),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: applyToAll,
                      title: Text(l10n.fileApplyToAll),
                      onChanged: (v) => setState(() => applyToAll = v ?? false),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              if (isBatch)
                TextButton(
                  // #40 批量模式：「跳过」（继续处理后续文件）
                  onPressed: () => Navigator.of(dialogContext).pop(
                    OverwriteConfirmResult(
                      choice: OverwriteChoice.skip,
                      applyToAll: applyToAll,
                    ),
                  ),
                  child: Text(l10n.fileSkipAction),
                )
              else
                TextButton(
                  // #41 单个模式：「取消」（中止本次操作）
                  onPressed: () => Navigator.of(dialogContext).pop(
                    const OverwriteConfirmResult(
                      choice: OverwriteChoice.cancel,
                    ),
                  ),
                  child: Text(l10n.commonCancel),
                ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(
                  OverwriteConfirmResult(
                    choice: OverwriteChoice.rename,
                    applyToAll: applyToAll,
                  ),
                ),
                child: Text(l10n.fileRenameAction),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(
                  OverwriteConfirmResult(
                    choice: OverwriteChoice.overwrite,
                    applyToAll: applyToAll,
                  ),
                ),
                child: Text(l10n.fileOverwriteAction),
              ),
            ],
          );
        },
      );
    },
  );
}
