import 'dart:io';
import 'dart:typed_data';

import 'download_destination.dart';

/// 基于真实目录路径的 [DownloadDestination]。
///
/// 面向 Android 应用私有目录、iOS 文档目录等可直接用 `File`
/// 写入的路径。开销小，也方便与其它工具共享文件。
class FileDestination implements DownloadDestination {
  /// 目标目录的绝对路径。
  final String directoryPath;

  FileDestination(this.directoryPath);

  /// [name] 拼接到目录后的完整绝对路径。
  String pathOf(String name) => '$directoryPath/$name';

  @override
  Future<bool> exists(String name) async => File(pathOf(name)).exists();

  @override
  Future<DownloadSink> open(String name, {required bool overwrite}) async {
    // `FileMode.write` 始终以新建/截断模式打开文件。
    //
    // 注意：逻辑上的 overwrite（是否复用已有文件）在不同目标下含义不同，
    // 本实现直接落盘到可见路径，即使 `false` 也可能把已有文件**截断**
    // 后覆盖写入。调用方在传 `overwrite: false` 前已通过 [exists] 确认文件
    // 不存在（冲突解决是 UI 层职责）。因此这里无论 [overwrite] 取何值
    // 都使用同一种写入模式（不像 SAF 那样自动重命名编号）。
    return FileSink(File(pathOf(name)));
  }

  @override
  Future<void> dispose() async {
    // 本地文件无需释放 scope，此处为空操作（no-op）。
  }
}

/// [FileDestination] 使用的写入流实现。
///
/// 构造时不立即创建真实文件，而是**延迟打开**（直到首次 flush 才生成
/// 实际文件。目录不存在等错误会在写入（首次 flush）时以 [FileSystemException]
/// 抛出）。0 字节空文件会在 close() 时正常生成（SFTP 下载成功时
/// 必定调用 close，因此该机制能正常工作）。
class FileSink implements DownloadSink {
  final File _file;
  final IOSink _sink;
  bool _closed = false;

  FileSink(this._file) : _sink = _file.openWrite(mode: FileMode.write);

  @override
  Future<void> add(Uint8List bytes) async {
    if (_closed) {
      throw StateError('FileSink is closed');
    }
    _sink.add(bytes);
    // 每次 add 都执行 flush，不让 IOSink 内部缓冲持续增长，使内存占用保持恒定
    // （验收⑥：与不全量加载进内存的策略保持一致）。
    await _sink.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _sink.close();
  }

  @override
  Future<void> deletePartial() async {
    // 先尽力 flush → 再尽力执行 File.delete。
    // 两步失败都静默忽略（与 SFTP 下载的清理逻辑对称）。
    try {
      await close();
    } catch (_) {
      // 静默忽略。
    }
    try {
      await _file.delete();
    } catch (_) {
      // 静默忽略。删不掉的残留文件交由调用方的错误上报处理。
    }
  }
}
