import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:dartssh2/src/sftp/sftp_statvfs.dart';

/// 实现了 [SftpClient] 接口的 fake。
///
/// 目录条目由 [entriesByPath] 提供。
/// 文件内容由 [contentsByPath] 提供，`open` 返回 [FakeSftpFile]。
class FakeSftpClient implements SftpClient {
  final Map<String, List<SftpName>> entriesByPath;
  final Map<String, Uint8List> contentsByPath;
  final String homeDirectory;
  final List<String> listdirCalls = [];
  final List<(String, String)> renameCalls = [];

  /// `close()` 被调用的次数（SftpClient 侧。用于验证调用方禁止 close 的约定）。
  int closeCalls = 0;

  /// `remove()` 被调用时的文件路径（用于验证部分删除）。
  final List<String> removeCalls = [];

  /// `open()` 返回的 [FakeSftpFile]（用于验证写入内容，#41）。
  final List<FakeSftpFile> openedFiles = [];

  FakeSftpClient({
    this.entriesByPath = const {},
    this.contentsByPath = const {},
    this.homeDirectory = '/home/user',
  });

  SftpName _makeEntry(String name, bool isDirectory, {int? size}) {
    final mode = SftpFileMode.value(isDirectory ? 0x41ED : 0x81A4);
    return SftpName(
      filename: name,
      longname: isDirectory ? 'drwxr-xr-x' : '-rw-r--r--',
      attr: SftpFileAttrs(
        mode: mode,
        size: isDirectory ? null : size,
        modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
      ),
    );
  }

  List<SftpName> _listFor(String path) {
    return entriesByPath[path] ??
        [
          _makeEntry('..', true),
          _makeEntry('.', true),
          _makeEntry('file.txt', false, size: 42),
        ];
  }

  @override
  final SSHPrintHandler? printDebug = null;

  @override
  final SSHPrintHandler? printTrace = null;

  @override
  Future<SftpHandsake> get handshake async => SftpHandsake(3, const {});

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    // SftpService.ensureDirectory 会用 try { } on SftpStatusError { mkdir } 调用 stat，
    // 不存在的路径要抛 SftpStatusError（抛 UnimplementedError 不会被捕获）。
    final isKnown =
        path == '/' ||
        path == '.' ||
        path == '..' ||
        path == homeDirectory ||
        entriesByPath.containsKey(path);
    if (!isKnown) {
      throw SftpStatusError(SftpStatusCode.noSuchFile, 'No such file');
    }
    return _makeEntry(path, true).attr;
  }

  @override
  Future<void> setStat(String path, SftpFileAttrs attrs) async {
    throw UnimplementedError();
  }

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    final file = FakeSftpFile(this, contentsByPath[path] ?? Uint8List(0));
    openedFiles.add(file);
    return file;
  }

  @override
  Future<int> download(
    String path,
    StreamSink<List<int>> destination, {
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 64 * 1024,
    int maxPendingRequests = 128,
    bool closeDestination = false,
  }) async {
    throw UnimplementedError();
  }

  @override
  Stream<List<SftpName>> readdir(String path) {
    return Stream.fromIterable([_listFor(path)]);
  }

  @override
  Future<List<SftpName>> listdir(String path) async {
    listdirCalls.add(path);
    return _listFor(path);
  }

  @override
  Future<void> remove(String filename) async {
    removeCalls.add(filename);
  }

  @override
  Future<void> mkdir(String path, [SftpFileAttrs? attrs]) async {}

  @override
  Future<void> rmdir(String dirname) async {}

  @override
  Future<String> absolute(String path) async {
    if (path == '.') return homeDirectory;
    return path;
  }

  @override
  Future<void> rename(String oldPath, String newPath) async {
    renameCalls.add((oldPath, newPath));
  }

  @override
  Future<String> readlink(String path) async {
    throw UnimplementedError();
  }

  @override
  Future<void> link(String linkPath, String targetPath) async {
    throw UnimplementedError();
  }

  @override
  Future<SftpStatVfs> statvfs(String path) async {
    throw UnimplementedError();
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

/// 继承自 [SftpFile] 的 fake。
///
/// 替换了 `read` / `writeBytes` / `close`。
/// `close()` 不调用 super，只统计 closeCalls
/// （super 的 close 会调用私有的 `_client._close(_handle)`，
/// 在 FakeSftpClient 上会变成 NoSuchMethodError）。
class FakeSftpFile extends SftpFile {
  Uint8List _content;
  final int? size;

  /// `close()` 被调用的次数（用于验证文件句柄是否正常 close）。
  int closeCalls = 0;

  /// #40 测试扩展: 分块 emit 的块大小（可在调用 read 时用 [emitChunkSize] 覆盖）。
  /// 未指定（null）时与原来一样单块 emit（兼容基础测试）。
  final int? emitChunkSize;

  /// #40 测试扩展: 每个块 emit 前 await 的钩子（可在调用 read 时用 [beforeEmit] 覆盖）。
  /// 返回的 Future 完成前该块不会 emit（用于取消边界测试）。
  final Future<void> Function(int chunkIndex)? beforeEmit;

  FakeSftpFile(
    SftpClient client,
    Uint8List content, {
    this.size,
    this.emitChunkSize,
    this.beforeEmit,
  }) : _content = content,
       super(client, Uint8List(0));

  /// 当前内容（只读）。测试用访问器。
  Uint8List get content => _content;

  @override
  Stream<Uint8List> read({
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 64 * 1024,
    int maxPendingRequests = 128,
    // #40 测试扩展: 指定时按该大小分块 emit。
    // 未指定（null、0 以下）时沿用实例默认值（未设置＝单块）。
    int? emitChunkSize,
    // #40 测试扩展: 每个块 emit 前 await 的钩子。
    // 返回的 Future 完成前该块不会 emit（用于取消边界测试）。
    Future<void> Function(int chunkIndex)? beforeEmit,
  }) async* {
    final start = offset.clamp(0, _content.length);
    final end = length == null
        ? _content.length
        : (start + length).clamp(0, _content.length);
    final slice = Uint8List.sublistView(_content, start, end);

    // 构建块序列（默认＝单块，扩展时＝按 emitChunkSize 分割）。
    final effectiveEmit = emitChunkSize ?? this.emitChunkSize;
    final effectiveBeforeEmit = beforeEmit ?? this.beforeEmit;
    final chunks = <Uint8List>[];
    if (effectiveEmit != null && effectiveEmit > 0) {
      for (var from = 0; from < slice.length; from += effectiveEmit) {
        var to = from + effectiveEmit;
        if (to > slice.length) to = slice.length;
        chunks.add(Uint8List.sublistView(slice, from, to));
      }
    } else {
      chunks.add(slice);
    }

    var done = 0;
    for (var i = 0; i < chunks.length; i++) {
      await effectiveBeforeEmit?.call(i);
      done += chunks[i].length;
      onProgress?.call(done);
      yield chunks[i];
    }
  }

  /// [SftpFile.readBytes] 的增量 override（优先于用户指示与计划中的「不需要」）。
  ///
  /// 切片语义与基础的 [read] override 完全一致，合并成 1 个 [Uint8List]
  /// 一起返回: start = `offset.clamp(0, 内容长度)`，end 在指定 length 时为
  /// `(start + length).clamp(0, 内容长度)`，未指定时为 `内容长度`（EOF 截断）。
  /// 不调用 super（dartssh2 的 readBytes 虽然走 read()，但为了把 `.clamp`
  /// 的取整等行为固定在唯一一处）。
  @override
  Future<Uint8List> readBytes({int? length, int offset = 0}) async {
    final start = offset.clamp(0, _content.length);
    final end = length == null
        ? _content.length
        : (start + length).clamp(0, _content.length);
    return Uint8List.sublistView(_content, start, end);
  }

  @override
  Future<SftpFileAttrs> stat() async {
    return SftpFileAttrs(
      mode: SftpFileMode.value(0x81A4),
      size: size ?? _content.length,
      modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
    );
  }

  @override
  Future<void> writeBytes(Uint8List data, {int offset = 0}) async {
    // 把 data 放到 offset 位置。连续调用 writeBytes（逐步增大 offset）能正确拼接。
    // offset 末尾超过当前内容长度时，用零填充扩展。
    final end = offset + data.length;
    if (end > _content.length) {
      final grown = Uint8List(end);
      grown.setRange(0, _content.length, _content);
      _content = grown;
    }
    _content.setRange(offset, end, data);
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}
