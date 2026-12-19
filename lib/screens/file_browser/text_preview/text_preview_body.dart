import 'package:flutter/material.dart';

import '../../../providers/markdown_preview_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/design_colors.dart';
import '../widgets/preview_status_view.dart';

/// 文本预览画面的状态 → 视图构建（展示层）。
///
/// 状态和读取（[markdownPreviewProvider]）由父画面（TextPreviewScreen）拥有，
/// 本 widget 只接收 props（state / onReload）负责显示。
/// 加载中 / 出错＋重试 / 超过上限 / 二进制 / 空文件 / 截断横幅都使用与 Markdown
/// 预览共用的 [PreviewStatusView] / [PreviewTruncatedBanner]，本文件只负责正文。
class TextPreviewBody extends StatelessWidget {
  const TextPreviewBody({
    super.key,
    required this.state,
    required this.onReload,
  });

  /// 读取状态（provider 提供，只读）。
  final MarkdownPreviewState state;

  /// 重新读取回调（出错时的重试按钮）。
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    if (state.isLoading) {
      return const PreviewStatusView.loading();
    }

    if (state.error != null) {
      // 读取失败（mdLoadFailed 已在 Provider 层包装）和 SSH 断开（mdSshLost）
      // 都可以重试恢复（重连后重新读取）。
      return PreviewStatusView.error(error: state.error!, onRetry: onReload);
    }

    if (state.isTooLarge) {
      // 超过上限时不显示正文，只提示（跳转前的 size 检查，或读取前的 stat 检查）。
      return PreviewStatusView.tooLarge(sizeMb: state.size ?? 0);
    }

    if (state.isBinary) {
      // 二进制文件不显示正文（isBinary 且 isTruncated 时也优先显示二进制）。
      return const PreviewStatusView.binary();
    }

    if (state.content.trim().isEmpty) {
      return const PreviewStatusView.empty();
    }

    final textColor = Theme.of(context).brightness == Brightness.dark
        ? DesignColors.textPrimary
        : DesignColors.textPrimaryLight;

    // 正文：等宽字体的可选择文本。截断提示只在有正文时显示。
    return Column(
      children: [
        if (state.isTruncated) const PreviewTruncatedBanner(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              state.content,
              style: AppTheme.monoTextStyle.copyWith(
                fontSize: 13,
                color: textColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
