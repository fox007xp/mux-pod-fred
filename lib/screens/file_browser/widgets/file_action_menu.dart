import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/sftp/file_entry.dart';
import '../../../theme/design_colors.dart';

/// 文件/目录的操作菜单
enum FileAction { open, download, rename, delete }

/// 用于显示操作菜单的 BottomSheet
class FileActionMenu {
  /// 是否为 .md / .markdown 文件（约定 #3）。
  ///
  /// [FileEntry.extension] 返回小写，因此直接比较无需转小写。
  /// 预览跳转的点击分支（file_browser_screen）与菜单的 open 入口显示
  /// 两处共用，将判断逻辑收敛到同一处。
  static bool isMarkdown(FileEntry entry) {
    final ext = entry.extension;
    return ext == 'md' || ext == 'markdown';
  }

  /// 文本预览的扩展名白名单（R45，全部小写）。
  static const Set<String> _textFileExtensions = {
    'txt',
    'log',
    'json',
    'yaml',
    'yml',
    'toml',
    'xml',
    'csv',
    'sh',
    'py',
    'js',
    'ts',
    'dart',
    'c',
    'h',
    'cpp',
    'java',
    'kt',
    'go',
    'rs',
    'rb',
    'php',
    'html',
    'css',
    'ini',
    'conf',
    'cfg',
  };

  /// 是否为文本预览对象文件（R45）。
  ///
  /// [FileEntry.extension] 已返回小写，因此比较不区分大小写。
  /// .md / .markdown 走 [isMarkdown]（Markdown 预览），不在白名单内；
  /// 无扩展名或不在白名单的文件保持原行为（点击弹操作菜单）。
  /// 与 [isMarkdown] 同样供点击分支（file_browser_screen）和菜单的 open
  /// 显示共用。
  static bool isTextFile(FileEntry entry) =>
      _textFileExtensions.contains(entry.extension);

  /// 显示操作菜单并返回用户选中的动作项
  static Future<FileAction?> show(BuildContext context, FileEntry entry) {
    return showModalBottomSheet<FileAction>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => _FileActionMenuContent(entry: entry),
    );
  }
}

class _FileActionMenuContent extends StatelessWidget {
  final FileEntry entry;

  const _FileActionMenuContent({required this.entry});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark
        ? DesignColors.textPrimary
        : DesignColors.textPrimaryLight;
    final subtitleColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 拖动把手
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: subtitleColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),

            // 文件信息头部区域
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(
                    entry.isDirectory ? Icons.folder : Icons.insert_drive_file,
                    color: entry.isDirectory
                        ? DesignColors.secondary
                        : subtitleColor,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          style: TextStyle(
                            color: textColor,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _buildInfoText(),
                          style: TextStyle(color: subtitleColor, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 4),

            // 可用操作项列表
            // open 只显示目录、.md/.markdown 和文本文件
            // （约定 #2：.md 文件的菜单打开 = 进入预览页，普通文本文件
            // 文本预览跳转（非目标类型文件隐藏 open 入口）。
            // rename/delete 在所有条目上都显示。
            if (entry.isDirectory ||
                FileActionMenu.isMarkdown(entry) ||
                FileActionMenu.isTextFile(entry))
              _buildActionTile(
                context,
                icon: Icons.folder_open,
                label: context.l10n.fileOpen,
                action: FileAction.open,
                textColor: textColor,
              ),
            // 仅下载普通文件（排除目录与符号链接）
            if (!entry.isDirectory && !entry.isSymlink)
              _buildActionTile(
                context,
                icon: Icons.download,
                label: context.l10n.fileDownload,
                action: FileAction.download,
                textColor: textColor,
              ),
            _buildActionTile(
              context,
              icon: Icons.edit,
              label: context.l10n.fileRename,
              action: FileAction.rename,
              textColor: textColor,
            ),
            _buildActionTile(
              context,
              icon: Icons.delete_outline,
              label: context.l10n.fileDelete,
              action: FileAction.delete,
              textColor: DesignColors.error,
              iconColor: DesignColors.error,
            ),
          ],
        ),
      ),
    );
  }

  String _buildInfoText() {
    final parts = <String>[entry.fullPath];
    if (!entry.isDirectory && entry.size != null) {
      parts.add(entry.formattedSize);
    }
    return parts.join('    ');
  }

  Widget _buildActionTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required FileAction action,
    required Color textColor,
    Color? iconColor,
  }) {
    return ListTile(
      leading: Icon(icon, color: iconColor ?? textColor, size: 22),
      title: Text(label, style: TextStyle(color: textColor, fontSize: 15)),
      onTap: () => Navigator.pop(context, action),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    );
  }
}
