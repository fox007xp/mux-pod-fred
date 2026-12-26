/// 传输速度的格式化显示（B/s、KB/s、MB/s、GB/s）。
///
/// 字节数显示复用 `FileEntry.formattedSize`（`lib/services/sftp/file_entry.dart`），
/// 因此本文件**仅提供速度格式化**工具，职责分开，不重复实现字节格式化。
/// （接上句）。
library;

/// 将速度（B/s）格式化为人类可读的字符串（`B/s` / `KB/s` / `MB/s` / `GB/s`）。
///
/// 沿用 `FileEntry.formattedSize` 的写法（4 档 if 分支 + `toStringAsFixed(1)`）
/// 踏襲（`lib/services/sftp/file_entry.dart:92-101`）。
String formatTransferSpeed(double bytesPerSec) {
  if (bytesPerSec < 1024) return '${bytesPerSec.toStringAsFixed(1)} B/s';
  if (bytesPerSec < 1024 * 1024) {
    return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
  }
  if (bytesPerSec < 1024 * 1024 * 1024) {
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  return '${(bytesPerSec / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB/s';
}
