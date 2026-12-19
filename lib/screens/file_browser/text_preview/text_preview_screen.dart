import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../providers/markdown_preview_provider.dart';
import '../../../services/sftp/file_entry.dart';
import '../../../theme/design_colors.dart';

import '../widgets/preview_status_view.dart';
import 'text_preview_body.dart';

/// 文本预览的大小上限（2MB）。
///
/// 正文是一个 [SelectableText]，整段文本在 UI 线程一次排版，文件越大等待越久
/// （实现时实测 1MB 约 0.3 秒、4MB 约 1.3 秒）。因此文本预览不沿用 Markdown
/// 预览的 20MB 上限（[maxPreviewBytes]）：超过本上限的文件在跳转前拒绝；
/// 一览里拿不到大小时，由 provider 在读取前按 [MarkdownPreviewNotifier.load]
/// 的 `maxBytes` 拒绝。
const int maxTextPreviewBytes = 2 * 1024 * 1024;

/// 文本预览画面（白名单扩展名的文本文件以纯文本显示）。
///
/// 读取复用 Markdown 预览的 [markdownPreviewProvider]（SFTP 读取、大小上限、
/// 二进制检测都在 Provider 内），本画面不另做 SFTP 读取。
/// 首次显示的流程与 Markdown 预览相同（H-3）：在 initState 的
/// postFrameCallback 里由画面侧调用 [MarkdownPreviewNotifier.load]
/// （push 之前不调用 load，避免 autoDispose 竞争）。状态通过 watch
/// [markdownPreviewProvider] 取得，显示构建交给 [TextPreviewBody]。
class TextPreviewScreen extends ConsumerStatefulWidget {
  const TextPreviewScreen({
    super.key,
    required this.connectionId,
    required this.entry,
  });

  final String connectionId;

  /// 预览对象的文本文件条目。
  final FileEntry entry;

  @override
  ConsumerState<TextPreviewScreen> createState() => _TextPreviewScreenState();
}

class _TextPreviewScreenState extends ConsumerState<TextPreviewScreen> {
  /// load 是否已经发起。load 在首帧之后才发起（H-3），发起之前正文按“加载中”
  /// 显示，不让还没有内容的初始状态命中空文件分支。
  bool _loadStarted = false;

  @override
  void initState() {
    super.initState();
    // H-3：首次 ref.watch 建立之后（首帧之后）才开始 load（画面侧驱动）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reload();
    });
  }

  void _reload() {
    if (!_loadStarted) setState(() => _loadStarted = true);
    ref
        .read(markdownPreviewProvider.notifier)
        .load(
          connectionId: widget.connectionId,
          entry: widget.entry,
          maxBytes: maxTextPreviewBytes,
        );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(markdownPreviewProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.textPreviewTitle)),
      body: Column(
        children: [
          // 标题下方的文件名（与 Markdown 预览切换栏里的文件名一行一致）。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? DesignColors.textMuted
                      : DesignColors.textMutedLight,
                ),
              ),
            ),
          ),
          Expanded(
            child: _loadStarted
                ? TextPreviewBody(state: state, onReload: _reload)
                : const PreviewStatusView.loading(),
          ),
        ],
      ),
    );
  }
}
