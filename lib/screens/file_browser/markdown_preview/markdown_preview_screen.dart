import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_ext.dart';
import '../../../providers/markdown_preview_provider.dart';
import '../../../services/sftp/file_entry.dart';
import '../../../theme/design_colors.dart';

import 'markdown_preview_body.dart';
import 'markdown_scroll_keys.dart';

/// Markdown 预览画面（显示通过 SFTP 获取的 .md/.markdown）。
///
/// Raw / Rendered 切换（画面本地 state）、各视图各自保持滚动位置
/// （per-view ×2、共识#5）、切换时把当前视图的滚动比例
/// （offset / maxScrollExtent）按比例联动应用到另一个视图。
///
/// 首次显示流程（H-3）: 在 initState 的 postFrameCallback 中由画面侧
/// 启动 [MarkdownPreviewNotifier.load]（不在 push 之前 load，
/// 避免 AutoDispose 竞争）。状态通过 watch [markdownPreviewProvider]
/// 显示（加载中 / 错误+重试 / 超过 20MB / 二进制 / 空 / 正文）。
///
/// 把状态持有（controllers / showRendered / 切换比例联动 / reload）与
/// 视图构建（[MarkdownPreviewBody]）分离后的唯一状态所有者。
class MarkdownPreviewScreen extends ConsumerStatefulWidget {
  const MarkdownPreviewScreen({
    super.key,
    required this.connectionId,
    required this.entry,
  });

  final String connectionId;

  /// 要预览的 .md / .markdown 条目。
  final FileEntry entry;

  /// 用于切换和滚动操作的稳定键（测试可引用）。
  /// 实体是中立的 [MarkdownScrollKeys] 的 static const（保持与头部同等的 const 声明）。
  static const Key rawScrollKey = MarkdownScrollKeys.rawScrollKey;
  static const Key renderedScrollKey = MarkdownScrollKeys.renderedScrollKey;

  @override
  ConsumerState<MarkdownPreviewScreen> createState() =>
      _MarkdownPreviewScreenState();
}

class _MarkdownPreviewScreenState extends ConsumerState<MarkdownPreviewScreen> {
  /// raw / rendered 各视图用的滚动控制器（per-view ×2、共识#5）。
  final ScrollController _rawController = ScrollController();
  final ScrollController _renderedController = ScrollController();

  /// 当前显示的视图（true = Rendered 为默认，D-4）。
  bool _showRendered = true;

  /// .md 文件所在的远程目录（相对路径图片的 SFTP 解析基准、共识#7）。
  late final String _mdBaseDirectory = p.posix.dirname(widget.entry.fullPath);

  @override
  void initState() {
    super.initState();
    // H-3: 首次 ref.watch 建立后立即开始 load()（由画面侧驱动）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reload();
    });
  }

  @override
  void dispose() {
    _rawController.dispose();
    _renderedController.dispose();
    super.dispose();
  }

  void _reload() {
    ref
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: widget.connectionId, entry: widget.entry);
  }

  /// 切换时把当前视图的滚动比例应用到另一个视图（共识#5）。
  ///
  /// ①把当前视图的 `offset / maxScrollExtent` 记录为比例
  /// （`maxScrollExtent <= 0` 时比例为 0）②切换之后、
  /// 用 `addPostFrameCallback` 对另一个视图执行 `jumpTo(比例 × 新 maxScrollExtent)`
  /// 应用。raw / rendered 的行结构差异通过比例对应来吸收。
  void _onToggleView(bool showRendered) {
    if (showRendered == _showRendered) return;
    final active = _showRendered ? _renderedController : _rawController;
    final target = _showRendered ? _rawController : _renderedController;
    final ratio = (active.hasClients && active.position.maxScrollExtent > 0)
        ? active.offset / active.position.maxScrollExtent
        : 0.0;

    setState(() => _showRendered = showRendered);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (target.hasClients && target.position.maxScrollExtent > 0) {
        target.jumpTo(ratio * target.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(markdownPreviewProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.mdPreviewTitle)),
      body: Column(
        children: [
          _buildToggleBar(context, l10n, isDark),
          Expanded(
            child: MarkdownPreviewBody(
              state: state,
              rawController: _rawController,
              renderedController: _renderedController,
              showRendered: _showRendered,
              mdBaseDirectory: _mdBaseDirectory,
              onReload: _reload,
            ),
          ),
        ],
      ),
    );
  }

  // --- 各部分的构建 ---

  /// 文件名 + Raw/Rendered 切换栏。
  Widget _buildToggleBar(
    BuildContext context,
    AppLocalizations l10n,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Expanded(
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
          const SizedBox(width: 12),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(l10n.mdRaw)),
              ButtonSegment(value: true, label: Text(l10n.mdRendered)),
            ],
            selected: {_showRendered},
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            onSelectionChanged: (selection) => _onToggleView(selection.first),
          ),
        ],
      ),
    );
  }
}
