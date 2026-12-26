import 'package:flutter/material.dart';

import '../../providers/download_provider.dart';
import '../../theme/design_colors.dart';
import '../../l10n/app_localizations.dart';

/// 下载传输 SnackBar 的展示规则（T12）。
///
/// 文案与颜色由 [downloadSnackBarDisplay] 统一派生，展示动作（ScaffoldMessenger）
/// 由 session 侧监听器执行。将规则设计为纯函数后，无需 pump 整个
/// TerminalScreen 即可测试各 phase 变化对应的展示结果。
class DownloadSnackBarDisplay {
  const DownloadSnackBarDisplay({required this.message, this.backgroundColor});

  final String message;
  final Color? backgroundColor;
}

/// 根据 downloadProvider 的 phase 变化派生 SnackBar 展示规则。
///
/// - **仅在 phase 变化时**返回规则，进度上报或回到 idle 时返回 null（不弹出）。
/// - completed（全部成功）：绿色 + 完成文案（已取消「打开」操作）
/// - completed（部分失敗）: 赤 + 集約（T16 補完）
/// - completed（全部跳过）：汇总展示（中性色，LOW#3）
/// - cancelled: 中立（既定色）
/// - error：红色 + 错误文案 + 汇总信息
DownloadSnackBarDisplay? downloadSnackBarDisplay(
  AppLocalizations l10n,
  DownloadState state,
  DownloadPhase? previousPhase,
) {
  if (previousPhase == state.phase) return null;
  final summary = l10n.fileDownloadResultSummary(
    state.completedCount,
    state.failedCount,
    state.skippedCount,
  );
  switch (state.phase) {
    case DownloadPhase.completed:
      if (state.errorMessage != null) {
        // 部分失败：红色 + 汇总报告（已取消「打开」操作）。
        return DownloadSnackBarDisplay(
          message: '${l10n.fileDownloadError}（$summary）',
          backgroundColor: DesignColors.error,
        );
      }
      // 全部跳过（成功 0、失败 0、仅跳过）：显示绿色「Download complete」易误导
      // 因此改为汇总展示（fileDownloadResultSummary，中性色），对应 review LOW#3。
      if (state.completedCount == 0 &&
          state.skippedCount > 0 &&
          state.failedCount == 0) {
        return DownloadSnackBarDisplay(message: summary);
      }
      // 全部成功（含成功与跳过混合）：绿色 + 完成文案。
      return DownloadSnackBarDisplay(
        message: l10n.fileDownloadComplete,
        backgroundColor: DesignColors.success,
      );
    case DownloadPhase.cancelled:
      return DownloadSnackBarDisplay(message: l10n.fileDownloadCancelled);
    case DownloadPhase.error:
      return DownloadSnackBarDisplay(
        message: '${l10n.fileDownloadError}（$summary）',
        backgroundColor: DesignColors.error,
      );
    default:
      return null;
  }
}
