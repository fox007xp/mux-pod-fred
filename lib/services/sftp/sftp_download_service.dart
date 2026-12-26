import '../background/transfer_activity.dart';
import 'package:dartssh2/dartssh2.dart';

import '../download/download_destination.dart';
import 'transfer_progress.dart';

/// SFTP 下载结果。
///
/// 保存单个下载任务的结果（远端路径与已传输字节数）。
/// 保存路径由 [DownloadDestination]（或调用方）管理，此处不重复保存。
class SftpDownloadResult {
  final String remotePath;
  final int bytesDownloaded;

  const SftpDownloadResult({
    required this.remotePath,
    required this.bytesDownloaded,
  });
}

/// SFTP 下载服务。
///
/// 将 `SftpFile.read()` 的流按 [defaultChunkSize]（64KB）分块，调用方
/// 逐块写入调用方提供的 [DownloadSink]，不一次性全读进内存（验收⑥）。
/// 由于保存目标的抽象（本地、SAF、iOS 安全作用域）由 [DownloadDestination] 承担，
/// 本服务的写入目标只依赖 [DownloadSink] 接口契约。
///
/// 取消复用基础层的 [TransferCancelToken] / [TransferCancelledException]
/// （不重复定义 #40 自定义类型）。**绝不调用 `sftp.close()`**
/// （遵循 `ssh_client.dart` 中「调用方不得调用 close()」的约定）。部分文件
/// 删除部分文件（取消/失败时）通过 [DownloadSink.deletePartial]（先 sink.close 再删除的
/// 尽力而为）的机制处理。
class SftpDownloadService {
  /// 默认分块大小（64KB）。
  static const defaultChunkSize = 64 * 1024;

  /// 把远端文件下载到 [openSink] 返回的 [DownloadSink] 中。
  ///
  /// - [sftp] 是调用方持有的缓存 SftpClient。**本方法
  ///   不调用 `sftp.close()`**（防止通道耗尽）。
  /// - [openSink] 是打开写入目标 [DownloadSink] 的回调（由调用方的
  ///   [DownloadDestination.open] 路径）。即使是 0 字节文件也会生成 sink
  ///   以具体实现（FileSink 等）为前提，通过 **sink 获取后的令牌检查**避免空文件
  ///   不留下残留（即使获取时已取消也调用 [DownloadSink.deletePartial]
  ///   调用后再 rethrow）。
  /// - [cancellation] 是取消请求令牌。在分块边界（以及写入前）
  ///   进行检查，若已取消则抛出 [TransferCancelledException]。
  /// - [onProgress] 每个分块都会调用（参数为**累计** doneBytes 和 totalBytes。
  ///   `totalBytes <= 0` 视为大小未知（基础契约）。EMA 计算和 100ms 节流
  ///   属于调用方（传输任务层）的职责。
  ///
  /// 成功时调用 [DownloadSink.close]（flush 并关闭），取消/失败时则
  /// 先调用 [DownloadSink.deletePartial]，再 rethrow 异常。
  Future<SftpDownloadResult> download({
    required SftpClient sftp,
    required String remotePath,
    required Future<DownloadSink> Function() openSink,
    required TransferCancelToken cancellation,
    void Function(int doneBytes, int totalBytes)? onProgress,
    int chunkSize = defaultChunkSize,
    int maxPendingRequests = 128,
  }) => TransferActivity.shared.run(
    () => _download(
      sftp: sftp,
      remotePath: remotePath,
      openSink: openSink,
      cancellation: cancellation,
      onProgress: onProgress,
      chunkSize: chunkSize,
      maxPendingRequests: maxPendingRequests,
    ),
  );

  Future<SftpDownloadResult> _download({
    required SftpClient sftp,
    required String remotePath,
    required Future<DownloadSink> Function() openSink,
    required TransferCancelToken cancellation,
    void Function(int doneBytes, int totalBytes)? onProgress,
    int chunkSize = defaultChunkSize,
    int maxPendingRequests = 128,
  }) async {
    // 1. 尽力获取文件大小（失败时 totalBytes=0，即大小未知）。
    var totalBytes = 0;
    try {
      totalBytes = (await sftp.stat(remotePath)).size ?? 0;
    } catch (_) {
      totalBytes = 0;
    }

    // 2. 获取 sink（经由 destination.open，0 字节文件最终也会生成
    //    以具体实现（FileSink 等）为前提。文件生成时机依赖实现：FileSink
    //    采用延迟打开，close 时才最终生成 0 字节文件）。
    //    若 openSink 本身失败则 sink 不存在，不执行部分文件删除。
    DownloadSink? sink;
    SftpFile? sftpFile;
    var doneBytes = 0;
    try {
      sink = await openSink();

      // 3. 写入前的令牌检查。0 字节文件不会有分块流过，因此
      //    在这里检查一次，不留下空文件残留（取消时也调用 deletePartial）。
      if (cancellation.isCancelled) {
        throw const TransferCancelledException('Download cancelled');
      }

      sftpFile = await sftp.open(remotePath, mode: SftpFileOpenMode.read);
      await for (final chunk in sftpFile.read(
        chunkSize: chunkSize,
        maxPendingRequests: maxPendingRequests,
      )) {
        // 在分块边界检查取消令牌（取消响应延迟不超过 1 个分块 64KB）。
        if (cancellation.isCancelled) {
          throw const TransferCancelledException('Download cancelled');
        }
        await sink.add(chunk);
        doneBytes += chunk.length;
        onProgress?.call(doneBytes, totalBytes);
      }
      // 兼具 flush 与 close。写入 I/O 错误（如磁盘满）在此暴露并进入 catch。
      await sink.close();
      return SftpDownloadResult(
        remotePath: remotePath,
        bytesDownloaded: doneBytes,
      );
    } catch (_) {
      // 清理部分文件（尽力删除不抛异常）。若已正常 close 过则
      // 不会进入此 catch，因此 deletePartial 只在失败/取消时调用。
      try {
        await sink?.deletePartial();
      } catch (_) {
        // 忽略清理异常。未能删掉的残留交由上层（Provider）的错误上报处理。
      }
      rethrow;
    } finally {
      // 文件句柄正常 close 1 次，绝不调用 sftp.close()。
      // close 失败（如 SSH 通道断开）不覆盖 rethrow 原异常（取消/写入 I/O 等）
      // 这里忽略不向上抛，避免覆盖原异常（评审 LOW#1）。
      try {
        await sftpFile?.close();
      } catch (_) {
        // 吞掉 close 异常（关闭失败不影响已做完部分清理的结果）。
      }
    }
  }

  /// 将远端路径的文件名转为安全的本地保存名（不抛异常）。
  ///
  /// 只提取远端 `basename(path)` 并去除 `/`、`\` 和控制字符。
  /// 若结果为空（或是 `.` / `..`）则回退补全为 `download_<yyyyMMdd_HHmmss>`。
  /// 非 ASCII 名称（如 `music.mp3`）原样保留（与面向服务器的 `sanitizeFilename`
  /// 直接替换为 `[a-zA-Z0-9._-]` 会破坏终端名称因此不复用）。
  static String sanitizeLocalName(String remotePath) {
    // 反斜杠也视为路径分隔符提取 basename（防止路径穿越）。
    final segments = remotePath
        .replaceAll(r'\', '/')
        .split('/')
        .where((s) => s.isNotEmpty);
    var name = segments.isEmpty ? '' : segments.last;
    // 去除 '/', '\' 和控制字符（U+0000-U+001F、U+007F）。
    name = name.replaceAll(RegExp(r'[/\\\x00-\x1F\x7F]'), '');
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'download_${_timestamp()}';
    }
    return name;
  }

  static String _timestamp() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }
}
