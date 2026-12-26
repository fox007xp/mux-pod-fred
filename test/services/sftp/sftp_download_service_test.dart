import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/download/download_destination.dart';
import 'package:flutter_muxpod/services/download/file_destination.dart';
import 'package:flutter_muxpod/services/sftp/sftp_download_service.dart';
import 'package:flutter_muxpod/services/sftp/transfer_progress.dart';

import '../../helpers/fake_sftp_client.dart';

/// 继承 [FakeSftpClient] 的下载测试用客户端。
///
/// - `stat`：目标路径在 [failStatFor] 中则抛异常（复现 stat 失败）。在 contentsByPath
///   包含该键时返回实际大小（用于验证 totalBytes）。
/// - `open`：返回带 [emitChunkSize] / [beforeEmit] 的 [FakeSftpFile]，最后
///   将实例记录到 [lastOpened]（用于验证文件 closeCalls）。
class _TestSftpClient extends FakeSftpClient {
  _TestSftpClient({
    required super.contentsByPath,
    this.emitChunkSize,
    this.beforeEmit,
    this.failStatFor = const {},
  });

  /// 流分块 emit 大小（透传给 FakeSftpFile）。
  final int? emitChunkSize;

  /// 每个分块 emit 前的钩子（透传给 FakeSftpFile，用于取消时机测试）。
  final Future<void> Function(int chunkIndex)? beforeEmit;

  /// 用于复现 stat 失败（大小未知）的远端路径集合。
  final Set<String> failStatFor;

  /// 最近一次由 open 返回的 [FakeSftpFile]。
  FakeSftpFile? lastOpened;

  @override
  Future<SftpFileAttrs> stat(String path, {bool followLink = true}) async {
    if (failStatFor.contains(path)) {
      throw SftpStatusError(SftpStatusCode.noSuchFile, 'No such file');
    }
    final content = contentsByPath[path];
    if (content != null) {
      return SftpFileAttrs(
        mode: SftpFileMode.value(0x81A4),
        size: content.length,
        modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
      );
    }
    return super.stat(path, followLink: followLink);
  }

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    final file = FakeSftpFile(
      this,
      contentsByPath[path] ?? Uint8List(0),
      emitChunkSize: emitChunkSize,
      beforeEmit: beforeEmit,
    );
    lastOpened = file;
    return file;
  }
}

/// `open()` 抛异常使下载开始失败的测试客户端。
class _OpenFailingSftp extends FakeSftpClient {
  _OpenFailingSftp({required super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    throw SftpStatusError(SftpStatusCode.failure, 'boom');
  }
}

/// `close()` 抛异常的 [FakeSftpFile]（用于 finally 关闭失败的回归测试）。
class _CloseFailingFile extends FakeSftpFile {
  _CloseFailingFile(
    super.client,
    super.content, {
    super.emitChunkSize,
    super.beforeEmit,
  });

  @override
  Future<void> close() async {
    closeCalls++;
    throw SftpError('close failed');
  }
}

/// `open()` 返回 [_CloseFailingFile] 的客户端。
class _CloseFailingSftp extends FakeSftpClient {
  _CloseFailingSftp({
    required super.contentsByPath,
    this.emitChunkSize,
    this.beforeEmit,
  });

  final int? emitChunkSize;
  final Future<void> Function(int chunkIndex)? beforeEmit;

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    return _CloseFailingFile(
      this,
      contentsByPath[path] ?? Uint8List(0),
      emitChunkSize: emitChunkSize,
      beforeEmit: beforeEmit,
    );
  }
}

/// `add()` 抛出写入 I/O 错误（相当于磁盘满）的 [DownloadSink]。
///
/// LOW#1（finally 中 `sftpFile.close()` 失败不覆盖 rethrow 原异常）的
/// 用于验证。复现 sftp.open 成功后写入阶段失败的场景。
class _ThrowingWriteSink implements DownloadSink {
  final File file;
  int addCalls = 0;
  int deletePartialCalls = 0;
  bool closed = false;

  _ThrowingWriteSink(this.file);

  @override
  Future<void> add(Uint8List bytes) async {
    addCalls++;
    throw const FileSystemException('disk full');
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> deletePartial() async {
    deletePartialCalls++;
    try {
      await file.delete();
    } catch (_) {}
  }
}

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sftp_dl_test_');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // 删除失败视为测试临时目录环境问题忽略（不属于断言范围）。
    }
  });

  Uint8List content300() =>
      Uint8List.fromList(List.generate(300, (i) => i % 256));

  /// 在临时目录下准备写入真实目录的 [FileDestination]。
  FileDestination destination() => FileDestination(tmp.path);

  group('SftpDownloadService.download', () {
    test('写入全部分块、按累计字节通知进度、不调用 sftp.close', () async {
      final content = content300();
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/data.bin': content},
        emitChunkSize: 100,
      );
      final progress = <(int, int)>[];
      final dest = destination();

      final result = await SftpDownloadService().download(
        sftp: sftp,
        remotePath: '/remote/data.bin',
        openSink: () => dest.open('data.bin', overwrite: false),
        cancellation: TransferCancelToken(),
        onProgress: (done, total) => progress.add((done, total)),
      );

      expect(result.remotePath, '/remote/data.bin');
      expect(result.bytesDownloaded, 300);
      // 验证有 300 字节按顺序写入了本地文件。
      expect(File('${tmp.path}/data.bin').readAsBytesSync(), content);
      // 3 个 100B 分块累计字节通知（totalBytes 来自 stat 的 300）。
      expect(progress, [(100, 300), (200, 300), (300, 300)]);
      // 禁止调用 sftp.close() 契约：客户端 close 次数为 0。
      expect(sftp.closeCalls, 0);
      // 文件句柄 close 在 finally 中执行 1 次。
      expect(sftp.lastOpened, isNotNull);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('取消：删除部分文件 + TransferCancelledException + 不调用 sftp.close', () async {
      final gate = Completer<void>();
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/data.bin': content300()},
        emitChunkSize: 100,
        beforeEmit: (i) async {
          // 在第 2 个分块 emit 前等待（直到测试触发取消）。
          if (i == 1) await gate.future;
        },
      );
      final token = TransferCancelToken();
      final dest = destination();

      final downloadFuture = SftpDownloadService().download(
        sftp: sftp,
        remotePath: '/remote/data.bin',
        openSink: () => dest.open('data.bin', overwrite: false),
        cancellation: token,
        onProgress: (done, total) {
          // 第 1 个分块（100B）写入完成时取消并释放门控。
          if (done == 100) {
            token.cancel();
            gate.complete();
          }
        },
      );

      await expectLater(
        downloadFuture,
        throwsA(isA<TransferCancelledException>()),
      );
      // 部分文件已按「sink.close（flush）→ File.delete」顺序删除。
      expect(File('${tmp.path}/data.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      expect(sftp.lastOpened, isNotNull);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('已取消令牌启动：抛异常、不创建本地文件、不执行 open', () async {
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/data.bin': content300()},
      );
      final token = TransferCancelToken()..cancel();
      final dest = destination();

      await expectLater(
        SftpDownloadService().download(
          sftp: sftp,
          remotePath: '/remote/data.bin',
          openSink: () => dest.open('never.bin', overwrite: false),
          cancellation: token,
        ),
        throwsA(isA<TransferCancelledException>()),
      );

      // 通过写入前的令牌检查不留空文件残留（已调用 deletePartial）。
      expect(File('${tmp.path}/never.bin').existsSync(), isFalse);
      expect(sftp.lastOpened, isNull); // 不会执行 open。
      expect(sftp.closeCalls, 0);
    });

    test('open 失败：rethrow 异常、无本地残留、closeCalls==0', () async {
      final sftp = _OpenFailingSftp(
        contentsByPath: {'/remote/data.bin': content300()},
      );
      final dest = destination();

      await expectLater(
        SftpDownloadService().download(
          sftp: sftp,
          remotePath: '/remote/data.bin',
          openSink: () => dest.open('data.bin', overwrite: false),
          cancellation: TransferCancelToken(),
        ),
        throwsA(isA<SftpStatusError>()),
      );

      // 由 openSink 创建（可能存在的）空文件会作为部分文件被删除。
      expect(File('${tmp.path}/data.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('流抛错：rethrow + 删除部分文件 + closeCalls==0 + 文件 closeCalls==1', () async {
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/data.bin': content300()},
        emitChunkSize: 100,
        beforeEmit: (i) async {
          // 在第 2 个分块 emit 前让流失败。
          if (i == 1) throw SftpError('remote read failed');
        },
      );
      final dest = destination();

      await expectLater(
        SftpDownloadService().download(
          sftp: sftp,
          remotePath: '/remote/data.bin',
          openSink: () => dest.open('data.bin', overwrite: false),
          cancellation: TransferCancelToken(),
        ),
        throwsA(isA<SftpError>()),
      );

      // 已写入到第 1 个分块（100B）的部分文件会被删除。
      expect(File('${tmp.path}/data.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      expect(sftp.lastOpened, isNotNull);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('openSink 失败（相当于写入 I/O 错误）：rethrow + 无残留', () async {
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/data.bin': content300()},
      );
      // 指定不存在的父目录作为写入位置 → FileSystemException（相当于磁盘写入失败）。
      // 新接口中写入目标由 openSink（FileSink）负责打开，早于远端 sftp.open
      // 会直接失败，因此不会执行 sftp.open。
      final dest = FileDestination('${tmp.path}/missing_dir');

      await expectLater(
        SftpDownloadService().download(
          sftp: sftp,
          remotePath: '/remote/data.bin',
          openSink: () => dest.open('data.bin', overwrite: false),
          cancellation: TransferCancelToken(),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(File('${tmp.path}/missing_dir/data.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
      // FileSink 写入采用延迟打开（首次 flush 时抛 FileSystemException）。
      // sftp.open 已成功，因此 finally 中会调用 1 次文件句柄 close。
      expect(sftp.lastOpened, isNotNull);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('stat 失败：totalBytes=0（未知）也传输所有分块', () async {
      final content = content300();
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/unknown.bin': content},
        emitChunkSize: 100,
        failStatFor: {'/remote/unknown.bin'},
      );
      final progress = <(int, int)>[];
      final dest = destination();

      final result = await SftpDownloadService().download(
        sftp: sftp,
        remotePath: '/remote/unknown.bin',
        openSink: () => dest.open('unknown.bin', overwrite: false),
        cancellation: TransferCancelToken(),
        onProgress: (done, total) => progress.add((done, total)),
      );

      expect(result.bytesDownloaded, 300);
      expect(File('${tmp.path}/unknown.bin').readAsBytesSync(), content);
      // stat 失败按尽力而为忽略并令 totalBytes=0（大小未知）。
      expect(progress, [(100, 0), (200, 0), (300, 0)]);
      expect(sftp.closeCalls, 0);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('0 字节文件：成功（bytesDownloaded==0 且创建空文件）', () async {
      final sftp = _TestSftpClient(
        contentsByPath: {'/remote/empty.bin': Uint8List(0)},
      );
      final dest = destination();

      final result = await SftpDownloadService().download(
        sftp: sftp,
        remotePath: '/remote/empty.bin',
        openSink: () => dest.open('empty.bin', overwrite: false),
        cancellation: TransferCancelToken(),
      );

      expect(result.bytesDownloaded, 0);
      expect(File('${tmp.path}/empty.bin').readAsBytesSync(), isEmpty);
      expect(sftp.closeCalls, 0);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('finally 中 close 失败也仍抛出原异常（取消）（LOW#1）', () async {
      final gate = Completer<void>();
      final sftp = _CloseFailingSftp(
        contentsByPath: {'/remote/data.bin': content300()},
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final token = TransferCancelToken();
      final dest = destination();

      final downloadFuture = SftpDownloadService().download(
        sftp: sftp,
        remotePath: '/remote/data.bin',
        openSink: () => dest.open('data.bin', overwrite: false),
        cancellation: token,
        onProgress: (done, total) {
          if (done == 100) {
            token.cancel();
            gate.complete();
          }
        },
      );

      // 即使 finally 的 close() 抛错，rethrow 的仍是 TransferCancelledException。
      await expectLater(
        downloadFuture,
        throwsA(isA<TransferCancelledException>()),
      );
      expect(File('${tmp.path}/data.bin').existsSync(), isFalse);
      expect(sftp.closeCalls, 0);
    });

    test('finally 中 close 失败也仍抛出原异常（写入 I/O 错误）（LOW#1）', () async {
      // 使用 sftp.open 成功后 add() 抛写入错误的 sink。
      // 通过 _CloseFailingSftp 使 finally 中的 sftpFile.close() 也失败，
      // 验证 rethrow 的原异常（FileSystemException）被保留。
      final sink = _ThrowingWriteSink(File('${tmp.path}/data.bin'));
      final sftp = _CloseFailingSftp(
        contentsByPath: {'/remote/data.bin': content300()},
      );

      await expectLater(
        SftpDownloadService().download(
          sftp: sftp,
          remotePath: '/remote/data.bin',
          openSink: () async => sink,
          cancellation: TransferCancelToken(),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(sink.addCalls, 1);
      expect(sink.deletePartialCalls, 1);
      expect(sftp.closeCalls, 0);
    });
  });

  group('SftpDownloadService.sanitizeLocalName', () {
    test('提取 basename（含路径穿越场景）', () {
      expect(
        SftpDownloadService.sanitizeLocalName('/home/user/music/song.mp3'),
        'song.mp3',
      );
      expect(SftpDownloadService.sanitizeLocalName('file.txt'), 'file.txt');
      expect(SftpDownloadService.sanitizeLocalName('/a/b/c'), 'c');
      expect(SftpDownloadService.sanitizeLocalName('/a/../b'), 'b');
      expect(
        SftpDownloadService.sanitizeLocalName(r'..\..\evil.sh'),
        'evil.sh',
      );
    });

    test('非 ASCII 名称保留（不复用面向服务器的 sanitizeFilename）', () {
      expect(SftpDownloadService.sanitizeLocalName('/remote/音楽.mp3'), '音楽.mp3');
    });

    test('去除反斜杠与控制字符等危险字符', () {
      expect(SftpDownloadService.sanitizeLocalName(r'a\b.txt'), 'b.txt');
      expect(
        SftpDownloadService.sanitizeLocalName('name\u0000ctrl.txt'),
        'namectrl.txt',
      );
      expect(SftpDownloadService.sanitizeLocalName('tab\u0009.txt'), 'tab.txt');
    });

    test('空、.、.. 补全为 download_<timestamp>（不抛错）', () {
      for (final input in ['', '/', '.', '..']) {
        final name = SftpDownloadService.sanitizeLocalName(input);
        expect(name, matches(RegExp(r'^download_\d{8}_\d{6}$')));
      }
    });
  });
}
