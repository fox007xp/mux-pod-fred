import '../background/transfer_activity.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'transfer_progress.dart';

/// SFTP 上传结果
class SftpUploadResult {
  final String remotePath;
  final int bytesWritten;

  const SftpUploadResult({
    required this.remotePath,
    required this.bytesWritten,
  });
}

/// SFTP 上传服务
class SftpService {
  static const _uuid = Uuid();
  static final _safeCharsRegex = RegExp(r'[^a-zA-Z0-9._-]');

  /// [uploadStream] 的默认分块大小（单次写请求的粒度）。
  ///
  /// 由于 dartssh2 的 SftpFileWriter 内部会按 16KB 包重新切分，
  /// 该值用于平衡进度通知频率与缓冲内存占用。
  static const int defaultChunkSize = 256 * 1024;

  /// 清洗文件名（仅允许安全字符）
  ///
  /// 把 [a-zA-Z0-9._-] 之外的字符全部替换为 `_`。
  ///
  /// ※ #41 通用上传（[uploadStream]）需要保留多字节原始文件名，因此
  /// 不使用本函数，改用 [safeRemotePath] 只防御路径结构。
  static String sanitizeFilename(String raw) {
    if (raw.isEmpty) return 'unnamed';
    return raw.replaceAll(_safeCharsRegex, '_');
  }

  /// 用时间戳加缩短 UUID 生成唯一文件名
  ///
  /// 例: img_20260403_143025_a3f2.png
  static String generateFilename(String prefix, String extension) {
    final timestamp = _timestamp();
    final shortUuid = _uuid.v4().substring(0, 4);
    final sanitizedExt = extension.startsWith('.')
        ? extension.substring(1)
        : extension;
    return '${sanitizeFilename(prefix)}${timestamp}_$shortUuid.$sanitizedExt';
  }

  /// 基于原文件名生成唯一文件名（供 #41 重命名选项使用）。
  ///
  /// 保留原名（含多字节字符名）的扩展名，
  /// 按 `名称_YYYYMMDD_HHMMSS_uuid4.扩展名` 格式避免重名冲突。
  /// 例: report.pdf -> report_20260403_143025_a3f2.pdf
  static String generateUniqueName(String originalName) {
    final base = p.basename(originalName);
    final dotIndex = base.lastIndexOf('.');
    final hasExtension = dotIndex > 0 && dotIndex < base.length - 1;
    final stem = hasExtension ? base.substring(0, dotIndex) : base;
    final extension = hasExtension ? base.substring(dotIndex) : '';
    final separator = stem.isEmpty || stem.endsWith('_') || stem.endsWith('-')
        ? ''
        : '_';
    final timestamp = _timestamp();
    final shortUuid = _uuid.v4().substring(0, 4);
    return '$stem$separator${timestamp}_$shortUuid$extension';
  }

  /// 安全拼接远程目录与文件名（防御路径穿越）。
  ///
  /// - 文件名通过 [p.basename] 去掉目录结构（`/`、`..`）
  /// - 目录部分用 [p.normalize] 做规范化
  /// - 多字节文件名原样保留，不做字符替换（🤝#3）
  static String safeRemotePath(String remoteDir, String filename) {
    final dir = p.normalize(remoteDir.isEmpty ? '.' : remoteDir);
    return p.join(dir, p.basename(filename));
  }

  /// 检查远程路径上是否存在文件或目录（用于冲突检测）。
  ///
  /// 存在返回 true，遇到 SftpStatusError（如 No such file）返回 false。
  static Future<bool> remoteFileExists(
    SftpClient sftp,
    String remotePath,
  ) async {
    try {
      await sftp.stat(remotePath);
      return true;
    } on SftpStatusError {
      return false;
    }
  }

  /// 检查远程目录是否存在，不存在则创建
  Future<void> ensureDirectory(SftpClient sftp, String remotePath) async {
    try {
      await sftp.stat(remotePath);
    } on SftpStatusError {
      await sftp.mkdir(remotePath);
    }
  }

  /// 上传完整字节数据（兼容旧接口与 #29 图片流程）。
  ///
  /// 内部委托给 [uploadStream] 实现，进度回调保持原有的
  /// 0.0~1.0 的 double 形式。
  Future<SftpUploadResult> upload({
    required SftpClient sftp,
    required String remoteDir,
    required String filename,
    required Uint8List bytes,
    void Function(double progress)? onProgress,
  }) {
    return uploadStream(
      sftp: sftp,
      remoteDir: remoteDir,
      filename: filename,
      source: Stream.value(bytes),
      totalBytes: bytes.length,
      onProgress: onProgress == null
          ? null
          : (progress) => onProgress(progress.fraction ?? 1.0),
    );
  }

  /// 流式输入的通用上传方法（#41）。
  ///
  /// - [source]：本地文件的读取流（如 XFile.openRead()）。
  ///   不全量读入内存，按 [chunkSize] 惰性分块写入，避免 OOM。
  /// - [totalBytes]：预先获取的总字节数，≤0 视为「大小未知」
  ///   （进度只显示传输速度）。
  /// - [cancelToken]：取消令牌。检测到取消时立即用 `SftpFileWriter.abort()`
  ///   中断写入并删除未写完的部分文件，然后抛出
  ///   [TransferCancelledException]。
  /// - [onProgress]：进度回调。按 [progressInterval] 节流，并结合
  ///   [TransferSpeedEma] 附带速度值（结束时必定上报最终进度值）。
  ///
  /// 失败时（取消或异常统一处理）先删除部分文件再原样 rethrow。
  Future<SftpUploadResult> uploadStream({
    required SftpClient sftp,
    required String remoteDir,
    required String filename,
    required Stream<Uint8List> source,
    required int totalBytes,
    int chunkSize = defaultChunkSize,
    TransferCancelToken? cancelToken,
    void Function(TransferProgress progress)? onProgress,
    Duration progressInterval = const Duration(milliseconds: 100),
  }) => TransferActivity.shared.run(
    () => _uploadStream(
      sftp: sftp,
      remoteDir: remoteDir,
      filename: filename,
      source: source,
      totalBytes: totalBytes,
      chunkSize: chunkSize,
      cancelToken: cancelToken,
      onProgress: onProgress,
      progressInterval: progressInterval,
    ),
  );

  Future<SftpUploadResult> _uploadStream({
    required SftpClient sftp,
    required String remoteDir,
    required String filename,
    required Stream<Uint8List> source,
    required int totalBytes,
    int chunkSize = defaultChunkSize,
    TransferCancelToken? cancelToken,
    void Function(TransferProgress progress)? onProgress,
    Duration progressInterval = const Duration(milliseconds: 100),
  }) async {
    final effectiveChunkSize = chunkSize <= 0 ? defaultChunkSize : chunkSize;
    final remotePath = safeRemotePath(remoteDir, filename);
    await ensureDirectory(sftp, p.dirname(remotePath));

    SftpFile? file;
    try {
      file = await sftp.open(
        remotePath,
        mode:
            SftpFileOpenMode.create |
            SftpFileOpenMode.write |
            SftpFileOpenMode.truncate,
      );

      final speedEma = TransferSpeedEma();
      final stopwatch = Stopwatch()..start();
      // 为保证首次进度必定上报，把上次通知时间初始化为足够久远的过去。
      var lastNotifyElapsed = -progressInterval.inMilliseconds;
      final effectiveTotal = totalBytes > 0 ? totalBytes : 0;

      void handleProgress(int ackedBytes) {
        if (onProgress == null) return;
        final elapsed = stopwatch.elapsedMilliseconds;
        if (elapsed - lastNotifyElapsed < progressInterval.inMilliseconds &&
            ackedBytes < effectiveTotal) {
          return;
        }
        lastNotifyElapsed = elapsed;
        onProgress(
          TransferProgress.fromBytes(
            ackedBytes,
            totalBytes: effectiveTotal,
            bytesPerSec: speedEma.update(ackedBytes),
          ),
        );
      }

      // 若在流内部抛异常，dartssh2 的 subscribe 会把它变成未捕获异常，
      // 因此取消与源错误改用信号量向外传递。
      final cancelSignal = Completer<void>();
      final errorSignal = Completer<Object>();
      Object? sourceError;

      final chunked = _chunkedUploadStream(
        source: source,
        chunkSize: effectiveChunkSize,
        cancelToken: cancelToken,
        onCancelled: () {
          if (!cancelSignal.isCompleted) cancelSignal.complete();
        },
        onError: (error) {
          sourceError = error;
          if (!errorSignal.isCompleted) errorSignal.complete(error);
        },
      );

      final writer = file.write(chunked, onProgress: handleProgress);

      final outcome = Completer<_UploadOutcome>();
      writer.done.then(
        (_) {
          if (!outcome.isCompleted) outcome.complete(_UploadOutcome.done);
        },
        onError: (Object error) {
          sourceError = error;
          if (!outcome.isCompleted) {
            outcome.complete(_UploadOutcome.sourceError);
          }
        },
      );
      cancelSignal.future.then((_) {
        if (!outcome.isCompleted) outcome.complete(_UploadOutcome.cancelled);
      });
      errorSignal.future.then((_) {
        if (!outcome.isCompleted) outcome.complete(_UploadOutcome.sourceError);
      });

      switch (await outcome.future) {
        case _UploadOutcome.cancelled:
          // 立即中断写入（done 完成后的重复 complete 自动忽略）。
          try {
            await writer.abort();
          } catch (_) {
            // already completed
          }
          throw const TransferCancelledException();
        case _UploadOutcome.sourceError:
          throw sourceError!;
        case _UploadOutcome.done:
          if (cancelToken?.isCancelled ?? false) {
            // 即使流结束与取消请求同时发生，也按取消处理
            throw const TransferCancelledException();
          }
          if (onProgress != null) {
            // 最终进度（100%）不节流，必定上报。
            onProgress(
              TransferProgress.fromBytes(
                writer.progress,
                totalBytes: effectiveTotal > 0
                    ? effectiveTotal
                    : writer.progress,
                bytesPerSec: speedEma.update(writer.progress),
              ),
            );
          }
          return SftpUploadResult(
            remotePath: remotePath,
            bytesWritten: writer.progress,
          );
      }
    } catch (_) {
      // 尝试清理未写完的部分文件（取消与异常共用）
      try {
        await sftp.remove(remotePath);
      } catch (_) {
        // 忽略清理失败
      }
      rethrow;
    } finally {
      await file?.close();
    }
  }

  /// 把输入流按 [chunkSize] 大小重新切分的生成器。
  ///
  /// - 每收到一批数据就检查 [cancelToken]，若已取消则
  ///   关闭流并调用 [onCancelled]（实际中断由 abort 完成）
  /// - 输入源错误不在流内抛出，改为传给 [onError] 回调
  /// - async* 的 yield 会跟随订阅方（SftpFileWriter）的 pause/resume，
  ///   因此背压可以一路传导回输入源
  Stream<Uint8List> _chunkedUploadStream({
    required Stream<Uint8List> source,
    required int chunkSize,
    required TransferCancelToken? cancelToken,
    required void Function() onCancelled,
    required void Function(Object error) onError,
  }) async* {
    final buffer = BytesBuilder(copy: false);
    try {
      await for (final data in source) {
        if (cancelToken?.isCancelled ?? false) {
          onCancelled();
          return;
        }
        buffer.add(data);
        while (buffer.length >= chunkSize) {
          final joined = buffer.takeBytes();
          buffer.add(joined.sublist(chunkSize));
          yield Uint8List.sublistView(joined, 0, chunkSize);
        }
      }
      if (cancelToken?.isCancelled ?? false) {
        onCancelled();
        return;
      }
      if (buffer.isNotEmpty) {
        yield buffer.takeBytes();
      }
    } catch (error) {
      onError(error);
    }
  }

  static String _timestamp() {
    final now = DateTime.now();
    return '${now.year}${_pad(now.month)}${_pad(now.day)}_'
        '${_pad(now.hour)}${_pad(now.minute)}${_pad(now.second)}';
  }

  static String _pad(int value) => value.toString().padLeft(2, '0');
}

/// [SftpService.uploadStream] 的内部结束状态标识。
enum _UploadOutcome { done, cancelled, sourceError }
