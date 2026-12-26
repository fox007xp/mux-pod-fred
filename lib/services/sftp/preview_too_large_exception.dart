/// 文件大小超过上限时抛出的异常。
///
/// Markdown 预览（20MB、`maxPreviewBytes`）与相对路径图片获取（5MB、
/// 图片用上限）两种场景下都由 [SftpBrowserService.readFileAsBytes] 抛出。
/// 调用方（Provider）捕获该异常后走「大小超限」的显示分支。
class PreviewTooLargeException implements Exception {
  /// 目标路径（经 `validatePath` 规范化后）。
  final String path;

  /// 服务端报告的大小（`stat()` 无法得知时为 null）。
  final int? size;

  /// 上限字节数。表示已超限。
  final int maxBytes;

  const PreviewTooLargeException({
    required this.path,
    this.size,
    required this.maxBytes,
  });

  @override
  String toString() {
    final sizeText = size == null ? 'size unknown' : 'size=$size';
    return 'PreviewTooLargeException: $path ($sizeText) exceeds maxBytes=$maxBytes';
  }
}
