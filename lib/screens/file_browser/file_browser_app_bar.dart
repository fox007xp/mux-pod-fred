import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/file_browser_provider.dart';
import '../../services/sftp/file_entry.dart';
import '../../providers/file_transfer_provider.dart';

/// 文件浏览器内部 AppBar（普通模式与多选模式）。
///
/// 多选模式显示已选数量、全选、批量下载与退出多选；普通模式显示
/// 上传、隐藏文件开关与排序菜单。传输中状态（禁用上传）及排序、
/// 隐藏文件选项通过 watch/read provider 获取，因此实现为 ConsumerWidget。
class FileBrowserAppBar extends ConsumerWidget {
  const FileBrowserAppBar({
    super.key,
    required this.state,
    required this.isDark,
    required this.colorScheme,
    required this.selectMode,
    required this.selectedCount,
    required this.onUpload,
    required this.onBatchDownload,
    required this.onSelectAll,
    required this.allSelected,
    required this.onExitSelection,
  });

  /// 页面根节点 watch 的值（当前路径、排序状态、隐藏文件显示开关）。
  final FileBrowserState state;

  final bool isDark;

  final ColorScheme colorScheme;

  /// 是否处于多选模式。
  final bool selectMode;

  /// 已选条目数量（多选标题与批量下载可用性判断用）。
  final int selectedCount;

  /// 开始上传（root 闭包当前路径后调用 runFileBrowserUpload）。
  final VoidCallback onUpload;

  /// 开始批量下载。
  final VoidCallback onBatchDownload;

  /// 全选（R44）。已全部选中时改为清空选中，是否全部选中由 [allSelected] 决定。
  final VoidCallback onSelectAll;

  /// 可选文件是否已全部选中（切换全选按钮的 tooltip）。
  final bool allSelected;

  /// 退出多选模式。
  final VoidCallback onExitSelection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 多选模式：数量 + 全选 + 批量下载（0 项时禁用）+ 取消选择，隐藏普通 actions。
    if (selectMode) {
      return SliverAppBar(
        floating: true,
        pinned: true,
        backgroundColor: colorScheme.surface.withValues(alpha: 0.95),
        surfaceTintColor: Colors.transparent,
        title: Text(
          context.l10n.fileSelectedCount(selectedCount),
          style: GoogleFonts.spaceGrotesk(
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          // 全选（R44）：全部已选中时 tooltip 切换为“取消全选”。
          IconButton(
            icon: const Icon(Icons.select_all, size: 22),
            tooltip: allSelected
                ? context.l10n.fileDeselectAll
                : context.l10n.fileSelectAll,
            onPressed: onSelectAll,
          ),
          IconButton(
            icon: const Icon(Icons.download, size: 22),
            tooltip: context.l10n.fileBatchDownload,
            onPressed: selectedCount == 0 ? null : onBatchDownload,
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 22),
            tooltip: context.l10n.fileClearSelection,
            onPressed: onExitSelection,
          ),
        ],
      );
    }

    final transferState = ref.watch(fileTransferProvider);
    final transferInProgress =
        transferState.phase == FileTransferPhase.uploading;
    final dirName = state.currentPath == '/'
        ? '/'
        : state.currentPath.split('/').where((s) => s.isNotEmpty).lastOrNull ??
              '/';

    return SliverAppBar(
      floating: true,
      pinned: true,
      backgroundColor: colorScheme.surface.withValues(alpha: 0.95),
      surfaceTintColor: Colors.transparent,
      title: Text(
        dirName,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      actions: [
        // 上传（#41，传输中禁用）
        IconButton(
          icon: const Icon(Icons.upload_file, size: 22),
          onPressed: transferInProgress ? null : onUpload,
          tooltip: context.l10n.fileUploadAction,
        ),
        // 隐藏文件开关
        IconButton(
          icon: Icon(
            state.showHidden ? Icons.visibility : Icons.visibility_off,
            size: 22,
          ),
          onPressed: () =>
              ref.read(fileBrowserProvider.notifier).toggleShowHidden(),
          tooltip: state.showHidden
              ? context.l10n.fileHideHiddenFiles
              : context.l10n.fileShowHiddenFiles,
        ),
        // 排序菜单
        PopupMenuButton<_SortSelection>(
          icon: const Icon(Icons.sort, size: 22),
          tooltip: context.l10n.fileSort,
          onSelected: (selection) {
            if (selection.isDirectionToggle) {
              ref
                  .read(fileBrowserProvider.notifier)
                  .setSort(state.sortOption, ascending: !state.sortAscending);
            } else {
              ref.read(fileBrowserProvider.notifier).setSort(selection.option!);
            }
          },
          itemBuilder: (context) => [
            for (final option in SortOption.values)
              PopupMenuItem(
                value: _SortSelection(option: option),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: state.sortOption == option
                          ? const Icon(Icons.check, size: 18)
                          : null,
                    ),
                    Text(_sortOptionLabel(context, option)),
                  ],
                ),
              ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: const _SortSelection(isDirectionToggle: true),
              child: Row(
                children: [
                  const SizedBox(width: 24),
                  Icon(
                    state.sortAscending
                        ? Icons.arrow_upward
                        : Icons.arrow_downward,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    state.sortAscending
                        ? context.l10n.fileSortAscending
                        : context.l10n.fileSortDescending,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _sortOptionLabel(BuildContext context, SortOption option) {
  final l10n = context.l10n;
  return switch (option) {
    SortOption.name => l10n.fileSortName,
    SortOption.size => l10n.fileSortSize,
    SortOption.date => l10n.fileSortDate,
    SortOption.type => l10n.fileSortType,
  };
}

/// 排序菜单项（选择排序字段或切换升降序方向）。
class _SortSelection {
  final SortOption? option;
  final bool isDirectionToggle;

  const _SortSelection({this.option, this.isDirectionToggle = false});
}
