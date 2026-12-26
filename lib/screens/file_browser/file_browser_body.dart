import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/file_browser_provider.dart';
import '../../services/sftp/file_entry.dart';
import '../../theme/design_colors.dart';
import 'widgets/file_list_tile.dart';

/// 文件浏览器内部列表主体（loading / error / empty / 列表行）。
///
/// provider 引用通过签名参数中的回调（onRetry / onNavigateUp 等）
/// 已重构为无状态组件，故以 StatelessWidget 实现。
class FileBrowserBody extends StatelessWidget {
  const FileBrowserBody({
    super.key,
    required this.state,
    required this.isDark,
    required this.selectMode,
    required this.selectedEntries,
    required this.onRetry,
    required this.onNavigateUp,
    required this.onEntryTap,
    required this.onEntryLongPress,
    required this.onEntryMenu,
  });

  /// 页面顶层 watch 的状态字段（loading / error / displayEntries / currentPath）。
  final FileBrowserState state;

  final bool isDark;

  /// 是否处于多选模式（点击与长按分支判断由 root 回调处理）。
  final bool selectMode;

  /// 当前已选中的条目集合（用于渲染勾选状态和切换选择）。
  final Set<FileEntry> selectedEntries;

  /// 出错时重试（root 闭包捕获 refresh）。
  final VoidCallback onRetry;

  /// 点击跳转到上级目录「..」（由 root 闭包处理取消选择和向上导航）。
  final VoidCallback onNavigateUp;

  /// 点击行回调（root 闭包内处理多选模式分支）。
  final ValueChanged<FileEntry> onEntryTap;

  /// 长按行回调（root 闭包内判断是否可选并进入选择模式）。
  final ValueChanged<FileEntry> onEntryLongPress;

  /// 行末菜单按钮（弹出菜单逻辑由 root 闭包处理）。
  final ValueChanged<FileEntry> onEntryMenu;

  @override
  Widget build(BuildContext context) {
    if (state.isLoading) {
      return SliverFillRemaining(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(context.l10n.fileLoading),
            ],
          ),
        ),
      );
    }

    if (state.error != null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 48,
                  color: DesignColors.error,
                ),
                const SizedBox(height: 16),
                Text(
                  context.l10n.fileErrorOccurred,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? DesignColors.textPrimary
                        : DesignColors.textPrimaryLight,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  state.error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark
                        ? DesignColors.textMuted
                        : DesignColors.textMutedLight,
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(context.l10n.fileRetry),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final entries = state.displayEntries;

    if (entries.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.folder_open,
                size: 48,
                color: isDark
                    ? DesignColors.textMuted
                    : DesignColors.textMutedLight,
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.fileEmptyDirectory,
                style: TextStyle(
                  fontSize: 15,
                  color: isDark
                      ? DesignColors.textMuted
                      : DesignColors.textMutedLight,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 80),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          // 非根目录时首行显示父目录「..」入口
          if (state.currentPath != '/') {
            if (index == 0) {
              return ListTile(
                leading: const Icon(Icons.subdirectory_arrow_left, size: 24),
                title: const Text('..', style: TextStyle(fontSize: 14)),
                onTap: onNavigateUp,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
              );
            }
            final entry = entries[index - 1];
            return _buildFileListTile(entry);
          }

          final entry = entries[index];
          return _buildFileListTile(entry);
        }, childCount: entries.length + (state.currentPath != '/' ? 1 : 0)),
      ),
    );
  }

  /// 组装列表行。选择模式下通过点击/长按可选文件
  /// 更新选中状态。普通模式下点击执行原逻辑，长按开始文件选择并
  /// 点击每行右侧按钮打开该条目单独的更多操作菜单。
  Widget _buildFileListTile(FileEntry entry) {
    return FileListTile(
      entry: entry,
      selectionMode: selectMode,
      selected: selectedEntries.contains(entry),
      onTap: () => onEntryTap(entry),
      onLongPress: () => onEntryLongPress(entry),
      onMenuPressed: () => onEntryMenu(entry),
    );
  }
}
