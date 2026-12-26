import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../../providers/markdown_preview_provider.dart';
import '../../../utils/external_links.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/design_colors.dart';
import '../widgets/preview_status_view.dart';
import '../widgets/sftp_markdown_image.dart';
import 'markdown_code_block.dart';
import 'markdown_scroll_keys.dart';

/// Markdown 预览画面的状态 → 视图构建（表现层）。
///
/// 状态、控制器、切换比例联动、重新加载都由父级
/// [MarkdownPreviewScreen]（State）持有，本 widget 只接收 props
/// （state / controllers / showRendered / mdBaseDirectory / onReload）
/// 并只负责显示。滚动稳定键引用中立的
/// [MarkdownScrollKeys]（不 import 画面本体，防止相互循环引用）。
class MarkdownPreviewBody extends StatelessWidget {
  const MarkdownPreviewBody({
    super.key,
    required this.state,
    required this.rawController,
    required this.renderedController,
    required this.showRendered,
    required this.mdBaseDirectory,
    required this.onReload,
  });

  /// Markdown 的状态（来自 provider，只读）。
  final MarkdownPreviewState state;

  /// raw / rendered 各视图用的滚动控制器（父级持有）。
  final ScrollController rawController;
  final ScrollController renderedController;

  /// 当前显示的视图（true = Rendered）。
  final bool showRendered;

  /// 相对路径图片的 SFTP 解析基准目录（父级持有）。
  final String mdBaseDirectory;

  /// 重新加载回调（出错时的重试按钮）。
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (state.isLoading) {
      return const PreviewStatusView.loading();
    }

    if (state.error != null) {
      // 获取失败（mdLoadFailed 已在 Provider 层包装）、SSH 断开
      // （mdSshLost）都能通过重试恢复（重连后重新加载）。
      return PreviewStatusView.error(error: state.error!, onRetry: onReload);
    }

    if (state.isTooLarge) {
      // 超过 20MB 一律拒绝并警告（共识#1）。只显示静态文案，不访问 SFTP。
      // size 为实际大小的 MB（向上取整，对应 LOW-1）。
      return PreviewStatusView.tooLarge(sizeMb: state.size ?? 0);
    }

    if (state.isBinary) {
      // 判定为二进制: 不按 Markdown 读取，显示专用文案（共识#1）。
      // isBinary && isTruncated 同时成立时也优先显示二进制（评审 #3
      // LOW-2: 不显示 content，截断横幅没有意义）。
      return const PreviewStatusView.binary();
    }

    if (state.content.trim().isEmpty) {
      return const PreviewStatusView.empty();
    }

    // 显示正文（只构建当前活动的视图，截断横幅仅在有正文时出现）
    return Column(
      children: [
        if (state.isTruncated) const PreviewTruncatedBanner(),
        Expanded(
          child: showRendered
              ? _buildRenderedView(context, state, isDark)
              : _buildRawView(state, isDark),
        ),
      ],
    );
  }

  /// Rendered 视图（MarkdownBody，带 per-view scroll controller）。
  Widget _buildRenderedView(
    BuildContext context,
    MarkdownPreviewState state,
    bool isDark,
  ) {
    return SingleChildScrollView(
      key: MarkdownScrollKeys.renderedScrollKey,
      controller: renderedController,
      padding: const EdgeInsets.all(16),
      child: MarkdownBody(
        data: state.content,
        // C-2: syntaxHighlighter 无法传入语言，因此不使用。
        // 从 code 元素的 class 属性（language-xxx）提取语言做高亮。
        builders: {'code': MarkdownCodeElementBuilder(isDark: isDark)},
        imageBuilder: (uri, title, alt) =>
            _buildImage(context, uri, title, alt),
        onTapLink: markdownOnTapLink,
      ),
    );
  }

  /// Raw 视图（原始文本，带 per-view scroll controller）。
  Widget _buildRawView(MarkdownPreviewState state, bool isDark) {
    return SingleChildScrollView(
      key: MarkdownScrollKeys.rawScrollKey,
      controller: rawController,
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        state.content,
        style: AppTheme.monoTextStyle.copyWith(
          fontSize: 13,
          color: isDark
              ? DesignColors.textPrimary
              : DesignColors.textPrimaryLight,
        ),
      ),
    );
  }

  /// 图片请求的安全解析（#10/#11、imageBuilder）。
  ///
  /// 判定委托给 [SftpMarkdownImage.resolveImage]:
  /// - 相对路径 → [SftpMarkdownImage]（SFTP 解析、5MB 上限、validatePath
  ///   未通过时用 placeholder）
  /// - https/http（仅限非 localhost / private IP）→ Image.network
  /// - data URI、其他 scheme、被拒绝 → placeholder＋alt（共识#7）
  Widget _buildImage(
    BuildContext context,
    Uri uri,
    String? title,
    String? alt,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolution = SftpMarkdownImage.resolveImage(
      uri: uri,
      mdBaseDirectory: mdBaseDirectory,
    );
    switch (resolution.kind) {
      case MarkdownImageResolvedKind.sftp:
        return SftpMarkdownImage(
          path: resolution.sftpPath!,
          alt: (alt != null && alt.isNotEmpty) ? alt : title,
        );
      case MarkdownImageResolvedKind.network:
        return Image.network(
          resolution.networkUri!.toString(),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : const SizedBox(width: 120, height: 60),
          errorBuilder: (context, error, stackTrace) =>
              SftpMarkdownImage.placeholder(
                alt: alt,
                title: title,
                isDark: isDark,
                // 与被拦截（broken_image）的情况区分开
                icon: Icons.image_not_supported,
              ),
        );
      case MarkdownImageResolvedKind.denied:
        return SftpMarkdownImage.placeholder(
          alt: alt,
          title: title,
          isDark: isDark,
        );
    }
  }
}

/// 点击链接时的 scheme 守卫（计划 §L2-4、L-2）。
///
/// 判定与启动委托给 util（lib/utils/external_links.dart，唯一来源）。
/// 只有 https/http 会用外部浏览器打开，`#anchor`（无 scheme）、`mailto:`、
/// `data:`、`javascript:`、`file:` 等一律不做处理（忽略点击）。
void markdownOnTapLink(String text, String? href, String title) {
  if (href == null) return;
  final uri = tryParseExternalHttpUri(href);
  if (uri == null) return;
  launchExternalUri(uri);
}
