import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;

import 'file_entry.dart';
import 'preview_too_large_exception.dart';

/// SFTP 文件浏览器服务
///
/// 提供目录列表读取、删除、重命名、新建文件夹等浏览操作。
/// 上传操作由 [SftpService] 负责。
class SftpBrowserService {
  static const _listTimeout = Duration(seconds: 10);

  /// 二进制检测所检查的头部块字节数（约 8KB）。
  ///
  /// 同时用于 [isLikelyBinary] 的 NUL 字节检测与 UTF-8 替换字符比例计算。
  static const int kBinaryCheckBytes = 8 * 1024;

  /// UTF-8 替换字符（U+FFFD）比例的阈值（约 1%）。
  ///
  /// 以 NUL 检测为主，本阈值作为兜底。
  /// 用于识别伪装成 .md 的非 UTF-8 编码文件（如 UTF-16）。
  static const double kBinaryReplacementRatio = 0.01;

  /// 获取目录列表
  ///
  /// 返回 [path] 目录内容对应的 [FileEntry] 列表，
  /// 排除 `.` 与 `..` 条目。超过超时时间（10 秒）时抛异常。
  Future<List<FileEntry>> listDirectory(SftpClient sftp, String path) async {
    final normalizedPath = validatePath(path);
    final names = await sftp.listdir(normalizedPath).timeout(_listTimeout);

    return names
        .where((n) => n.filename != '.' && n.filename != '..')
        .map((n) => FileEntry.fromSftpName(n, normalizedPath))
        .toList();
  }

  /// 删除文件
  Future<void> deleteFile(SftpClient sftp, String path) async {
    final normalizedPath = validatePath(path);
    await sftp.remove(normalizedPath);
  }

  /// 删除目录（仅限空目录）
  Future<void> deleteDirectory(SftpClient sftp, String path) async {
    final normalizedPath = validatePath(path);
    await sftp.rmdir(normalizedPath);
  }

  /// 重命名文件或目录
  Future<void> rename(SftpClient sftp, String oldPath, String newPath) async {
    final normalizedOld = validatePath(oldPath);
    final normalizedNew = validatePath(newPath);
    await sftp.rename(normalizedOld, normalizedNew);
  }

  /// 创建目录
  Future<void> createDirectory(SftpClient sftp, String path) async {
    final normalizedPath = validatePath(path);
    await sftp.mkdir(normalizedPath);
  }

  /// 获取用户主目录路径
  Future<String> getHomeDirectory(SftpClient sftp) async {
    return await sftp.absolute('.');
  }

  /// 带上限地读取文件内容
  ///
  /// 先用 [validatePath] 规范化 [path] 并以只读模式打开，若 `stat()` 大小超过
  /// [maxBytes]，则在**读取之前**抛出 [PreviewTooLargeException]。
  /// 针对大小未知（stat 为 null）或正在增长的文件，始终按
  /// `readBytes(length: maxBytes + 1)` 读取，若读到了超过 [maxBytes] 的字节
  ///（返回值 `isTruncated == true`）则据此判定发生截断。
  ///
  /// 返回 named record `({Uint8List bytes, bool isTruncated})`。
  ///
  /// ## close 约定（重要）
  /// - [SftpFile] 打开后**必须**调用 `close()`（由 finally 保证）。
  /// - [SftpClient] **绝不**调用 `close()`，因为它由 SshClient 缓存管理；
  ///   若关闭会导致 SSH 通道耗尽的线上故障（见 939a298）。
  static Future<({Uint8List bytes, bool isTruncated})> readFileAsBytes(
    SftpClient sftp,
    String path, {
    required int maxBytes,
  }) async {
    final normalizedPath = validatePath(path);
    final file = await sftp.open(normalizedPath, mode: SftpFileOpenMode.read);
    try {
      // 读取前检查大小（符号链接取跟随后的真实大小，仅作参考，共识 #4）
      final attrs = await file.stat();
      final size = attrs.size;
      if (size != null && size > maxBytes) {
        throw PreviewTooLargeException(
          path: normalizedPath,
          size: size,
          maxBytes: maxBytes,
        );
      }
      // 按上限 +1 字节读取（兼顾大小未知与增长文件的截断检测）
      final bytes = await file.readBytes(length: maxBytes + 1);
      return (bytes: bytes, isTruncated: bytes.length > maxBytes);
    } finally {
      // SftpFile 必须 close，SftpClient 不 close（遵循缓存契约）。
      await file.close();
    }
  }

  /// 判断内容是否可能为二进制的纯函数
  ///
  /// 满足任一条件即判为二进制：
  /// ① 前 [kBinaryCheckBytes]（8KB）块中检测到 NUL 字节（0x00）
  ///   （主要判据，基本可确定：文本 .md 几乎不含 NUL）
  /// ② UTF-8 解码（`allowMalformed: true`）后的替换字符（U+FFFD）比例超过
  ///   [kBinaryReplacementRatio]（兜底判据，防御非 UTF-8 编码）
  /// 空字节数组返回 false。
  ///
  /// 无副作用（同步纯函数），具体文本解码由调用方负责，这里不做。
  static bool isLikelyBinary(Uint8List bytes) {
    if (bytes.isEmpty) return false;
    final head = bytes.length < kBinaryCheckBytes
        ? bytes
        : Uint8List.sublistView(bytes, 0, kBinaryCheckBytes);
    for (final b in head) {
      if (b == 0x00) return true;
    }
    final decoded = utf8.decode(head, allowMalformed: true);
    var replacementCount = 0;
    for (final rune in decoded.runes) {
      if (rune == 0xFFFD) replacementCount++;
    }
    return replacementCount / decoded.runes.length > kBinaryReplacementRatio;
  }

  /// 规范化并校验路径
  ///
  /// 通过规范化路径防止目录穿越（path traversal）攻击。
  /// 仅允许绝对路径。
  static String validatePath(String path) {
    if (path.isEmpty) return '/';
    final normalized = p.posix.normalize(path);
    if (!normalized.startsWith('/')) {
      return '/$normalized';
    }
    return normalized;
  }

  /// 对条目排序
  List<FileEntry> sortEntries(
    List<FileEntry> entries,
    SortOption option,
    bool ascending,
  ) {
    final sorted = List<FileEntry>.from(entries);
    sorted.sort((a, b) {
      // 目录始终排在最前
      if (a.isDirectory && !b.isDirectory) return -1;
      if (!a.isDirectory && b.isDirectory) return 1;

      int result;
      switch (option) {
        case SortOption.name:
          result = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case SortOption.size:
          result = (a.size ?? 0).compareTo(b.size ?? 0);
        case SortOption.date:
          result = (a.modifiedTime ?? 0).compareTo(b.modifiedTime ?? 0);
        case SortOption.type:
          result = a.extension.compareTo(b.extension);
          if (result == 0) {
            result = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
      }
      return ascending ? result : -result;
    });
    return sorted;
  }

  /// 过滤隐藏文件
  List<FileEntry> filterHidden(List<FileEntry> entries, bool showHidden) {
    if (showHidden) return entries;
    return entries.where((e) => !e.isHidden).toList();
  }
}
