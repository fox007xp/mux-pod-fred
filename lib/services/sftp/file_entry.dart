import 'package:dartssh2/dartssh2.dart';

/// 排序选项
enum SortOption { name, size, date, type }

/// 远程文件系统的条目（文件或目录）
class FileEntry {
  final String name;
  final String fullPath;
  final bool isDirectory;
  final bool isSymlink;
  final int? size;
  final int? modifiedTime;
  final String? permissionString;

  const FileEntry({
    required this.name,
    required this.fullPath,
    required this.isDirectory,
    this.isSymlink = false,
    this.size,
    this.modifiedTime,
    this.permissionString,
  });

  /// 从 SftpName 生成 FileEntry
  factory FileEntry.fromSftpName(SftpName sftpName, String parentPath) {
    final attr = sftpName.attr;
    final isLink = attr.isSymbolicLink;
    // 符号链接时，用 longname 开头的 'd' 判定是否为目录链接
    final isDir =
        attr.isDirectory ||
        (isLink && sftpName.longname.isNotEmpty && sftpName.longname[0] == 'd');
    final name = sftpName.filename;
    final fullPath = parentPath.endsWith('/')
        ? '$parentPath$name'
        : '$parentPath/$name';

    return FileEntry(
      name: name,
      fullPath: fullPath,
      isDirectory: isDir,
      isSymlink: isLink,
      size: isDir ? null : attr.size,
      modifiedTime: attr.modifyTime,
      permissionString: _formatPermissions(attr.mode),
    );
  }

  /// 是否为隐藏文件（点文件）
  bool get isHidden => name.startsWith('.');

  /// 获取文件扩展名
  String get extension {
    final dotIndex = name.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == name.length - 1) return '';
    return name.substring(dotIndex + 1).toLowerCase();
  }

  /// 把更新时间转换成 DateTime
  DateTime? get modifiedDateTime {
    if (modifiedTime == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(modifiedTime! * 1000);
  }

  /// 把大小格式化成易读形式
  String get formattedSize {
    if (size == null) return '';
    if (size! < 1024) return '$size B';
    if (size! < 1024 * 1024) return '${(size! / 1024).toStringAsFixed(1)} KB';
    if (size! < 1024 * 1024 * 1024) {
      return '${(size! / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(size! / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  /// 从 SftpFileMode 生成权限字符串（例如 "rwxr-xr-x"）
  static String? _formatPermissions(SftpFileMode? mode) {
    if (mode == null) return null;
    final raw = mode.value & 0x1FF;
    final buf = StringBuffer();
    for (var i = 8; i >= 0; i--) {
      if (raw & (1 << i) != 0) {
        switch (i % 3) {
          case 2:
            buf.write('r');
          case 1:
            buf.write('w');
          case 0:
            buf.write('x');
        }
      } else {
        buf.write('-');
      }
    }
    return buf.toString();
  }

  @override
  String toString() => 'FileEntry($name, dir=$isDirectory, size=$size)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FileEntry &&
          runtimeType == other.runtimeType &&
          fullPath == other.fullPath;

  @override
  int get hashCode => fullPath.hashCode;
}
