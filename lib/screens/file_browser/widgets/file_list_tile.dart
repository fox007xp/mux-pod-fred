import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../services/sftp/file_entry.dart';
import '../../../theme/design_colors.dart';

/// 文件/目录列表项 ListTile
class FileListTile extends StatelessWidget {
  final FileEntry entry;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onMenuPressed;

  /// 是否处于多选模式（仅多选时显示复选框）。
  final bool selectionMode;

  /// 是否已被选中（多选模式下高亮并显示勾选图标）。
  final bool selected;

  const FileListTile({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onLongPress,
    required this.onMenuPressed,
    this.selectionMode = false,
    this.selected = false,
  });

  /// 是否可被选择（可下载对象 = 普通文件，排除符号链接）。
  /// 与 FileActionMenu 的下载显示条件一致）。
  bool get _selectable => !entry.isDirectory && !entry.isSymlink;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark
        ? DesignColors.textPrimary
        : DesignColors.textPrimaryLight;
    final subtitleColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;

    return ListTile(
      selected: selectionMode && selected,
      selectedTileColor: Theme.of(
        context,
      ).colorScheme.primary.withValues(alpha: 0.08),
      leading: _buildIcon(isDark),
      title: Text(
        entry.name,
        style: TextStyle(
          color: textColor,
          fontSize: 14,
          fontWeight: entry.isDirectory ? FontWeight.w500 : FontWeight.w400,
        ),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
      subtitle: _buildSubtitle(subtitleColor),
      trailing: _buildTrailing(context),
      onTap: onTap,
      onLongPress: onLongPress,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    );
  }

  /// 普通状态下所有条目都显示单项操作菜单；多选模式下则
  /// 仅可下载的文件显示复选框，目录与符号链接保持普通行
  /// 符号链接不显示尾部操作区（trailing）。
  Widget? _buildTrailing(BuildContext context) {
    if (selectionMode) {
      if (!_selectable) return null;
      return Checkbox(value: selected, onChanged: (_) => onTap());
    }
    return IconButton(
      icon: const Icon(Icons.more_vert),
      tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
      onPressed: onMenuPressed,
    );
  }

  Widget _buildIcon(bool isDark) {
    IconData icon;
    Color color;

    if (entry.isSymlink) {
      icon = Icons.link;
      color = DesignColors.terminalCyan;
    } else if (entry.isDirectory) {
      icon = Icons.folder;
      color = DesignColors.secondary;
    } else {
      icon = _getFileIcon(entry.extension);
      color = isDark
          ? DesignColors.textSecondary
          : DesignColors.textSecondaryLight;
    }

    return Icon(icon, color: color, size: 24);
  }

  Widget? _buildSubtitle(Color color) {
    final parts = <String>[];

    if (entry.permissionString != null) {
      parts.add(entry.permissionString!);
    }

    if (!entry.isDirectory && entry.size != null) {
      parts.add(entry.formattedSize);
    }

    if (entry.modifiedDateTime != null) {
      parts.add(DateFormat('yyyy-MM-dd').format(entry.modifiedDateTime!));
    }

    if (parts.isEmpty) return null;

    return Text(
      parts.join('  '),
      style: TextStyle(color: color, fontSize: 12),
      overflow: TextOverflow.ellipsis,
    );
  }

  static IconData _getFileIcon(String extension) {
    return switch (extension) {
      'md' || 'txt' || 'log' || 'csv' => Icons.description,
      'dart' ||
      'py' ||
      'js' ||
      'ts' ||
      'go' ||
      'rs' ||
      'java' ||
      'c' ||
      'cpp' ||
      'h' ||
      'rb' ||
      'sh' ||
      'bash' ||
      'zsh' => Icons.code,
      'json' ||
      'yaml' ||
      'yml' ||
      'toml' ||
      'xml' ||
      'ini' ||
      'conf' ||
      'cfg' => Icons.settings,
      'jpg' ||
      'jpeg' ||
      'png' ||
      'gif' ||
      'svg' ||
      'webp' ||
      'bmp' ||
      'ico' => Icons.image,
      'mp4' || 'mov' || 'avi' || 'mkv' || 'webm' => Icons.movie,
      'mp3' || 'wav' || 'flac' || 'ogg' || 'aac' => Icons.audio_file,
      'pdf' => Icons.picture_as_pdf,
      'zip' || 'tar' || 'gz' || 'bz2' || 'xz' || '7z' || 'rar' => Icons.archive,
      _ => Icons.insert_drive_file,
    };
  }
}
