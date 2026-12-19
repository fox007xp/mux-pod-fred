import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';

/// Markdown 预览与文本预览共用的状态视图。
///
/// 两个预览在“加载中 / 出错＋重试 / 超过上限 / 二进制 / 空文件”时显示的图标、
/// 文案、字号、颜色和间距只在这里定义一次，两个 body 都使用本 widget，
/// 避免各写一份后改一处漏另一处。文案沿用 Markdown 预览的既有键（md*）。
/// 除加载中外都是居中排版，带 32 像素内边距。
class PreviewStatusView extends StatelessWidget {
  const PreviewStatusView._(
    this._status, {
    super.key,
    String? error,
    VoidCallback? onRetry,
    int? sizeMb,
  }) : _error = error,
       _onRetry = onRetry,
       _sizeMb = sizeMb;

  /// 加载中。
  const PreviewStatusView.loading({Key? key})
    : this._(_PreviewStatus.loading, key: key);

  /// 读取失败或 SSH 断开：显示 [error]，点“重试”调用 [onRetry]。
  const PreviewStatusView.error({
    Key? key,
    required String error,
    required VoidCallback onRetry,
  }) : this._(_PreviewStatus.error, key: key, error: error, onRetry: onRetry);

  /// 超过预览上限：[sizeMb] 是文件实际大小的 MB 数（向上取整）。
  const PreviewStatusView.tooLarge({Key? key, required int sizeMb})
    : this._(_PreviewStatus.tooLarge, key: key, sizeMb: sizeMb);

  /// 二进制文件（不显示正文）。
  const PreviewStatusView.binary({Key? key})
    : this._(_PreviewStatus.binary, key: key);

  /// 空文件。
  const PreviewStatusView.empty({Key? key})
    : this._(_PreviewStatus.empty, key: key);

  final _PreviewStatus _status;
  final String? _error;
  final VoidCallback? _onRetry;
  final int? _sizeMb;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark
        ? DesignColors.textPrimary
        : DesignColors.textPrimaryLight;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    final l10n = context.l10n;

    final IconData icon;
    final Color iconColor;
    final String message;
    final TextStyle messageStyle;
    String? detail;
    Widget? action;
    switch (_status) {
      case _PreviewStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case _PreviewStatus.error:
        icon = Icons.warning_amber_rounded;
        iconColor = DesignColors.error;
        message = _error!;
        messageStyle = TextStyle(fontSize: 14, color: textColor);
        action = ElevatedButton.icon(
          onPressed: _onRetry,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(l10n.mdRetry),
        );
      case _PreviewStatus.tooLarge:
        icon = Icons.error_outline;
        iconColor = DesignColors.warning;
        message = l10n.mdFileTooLargeTitle;
        messageStyle = TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: textColor,
        );
        detail = l10n.mdFileTooLargeMessage(_sizeMb ?? 0);
      case _PreviewStatus.binary:
        icon = Icons.insert_drive_file_outlined;
        iconColor = mutedColor;
        message = l10n.mdBinaryFile;
        messageStyle = TextStyle(fontSize: 14, color: mutedColor);
      case _PreviewStatus.empty:
        icon = Icons.article_outlined;
        iconColor = mutedColor;
        message = l10n.mdEmpty;
        messageStyle = TextStyle(fontSize: 14, color: mutedColor);
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: iconColor),
            const SizedBox(height: 16),
            Text(message, textAlign: TextAlign.center, style: messageStyle),
            if (detail != null) ...[
              const SizedBox(height: 8),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: mutedColor),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 24), action],
          ],
        ),
      ),
    );
  }
}

/// 预览状态种类（[PreviewStatusView] 内部使用）。
enum _PreviewStatus { loading, error, tooLarge, binary, empty }

/// 预览正文被截断时显示在正文上方的横幅（Markdown 预览与文本预览共用）。
///
/// 截断保护只在拿不到文件大小时触发：读取按“上限＋1 字节”进行，超出上限即截断。
class PreviewTruncatedBanner extends StatelessWidget {
  const PreviewTruncatedBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      color: DesignColors.warning.withValues(alpha: 0.15),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: DesignColors.warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.mdTruncatedMessage,
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? DesignColors.textSecondary
                    : DesignColors.textSecondaryLight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
