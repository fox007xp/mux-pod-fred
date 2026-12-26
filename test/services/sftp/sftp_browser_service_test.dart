import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/sftp/preview_too_large_exception.dart';
import 'package:flutter_muxpod/services/sftp/sftp_browser_service.dart';

import '../../helpers/fake_sftp_client.dart';

/// 可注入 readBytes 调用次数、stat 大小及 readBytes 异常的 [FakeSftpFile]
/// 测试子类（不改动公共基础 helper）。
class _CountingFakeSftpFile extends FakeSftpFile {
  final Object? _readError;

  int readBytesCalls = 0;

  _CountingFakeSftpFile(
    super.client,
    super.content, {
    int? statSize,
    Object? readError,
  }) : _readError = readError,
       super(size: statSize);

  @override
  Future<Uint8List> readBytes({int? length, int offset = 0}) async {
    readBytesCalls++;
    final error = _readError;
    if (error != null) throw error;
    return super.readBytes(length: length, offset: offset);
  }
}

/// 在 open 时创建并记录 [_CountingFakeSftpFile] 的测试客户端。
///
/// 与 image_transfer_provider_test 里的 _RecordingSftpClient 同一类写法，
/// 不改动公共的 [FakeSftpClient]。
class _CountingSftpClient extends FakeSftpClient {
  _CountingSftpClient({
    super.contentsByPath,
    this.sizesByPath = const {},
    this.readErrorsByPath = const {},
  });

  /// 按路径指定的 stat 大小（未指定则取内容长度）。
  final Map<String, int> sizesByPath;

  /// 按路径指定的 readBytes 抛出的异常（验证 IO 异常向上传播）。
  final Map<String, Object> readErrorsByPath;

  /// 传给 open()（已规范化）的路径记录。
  final List<String> openPaths = [];

  _CountingFakeSftpFile? lastOpened;

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    openPaths.add(path);
    final file = _CountingFakeSftpFile(
      this,
      contentsByPath[path] ?? Uint8List(0),
      statSize: sizesByPath[path],
      readError: readErrorsByPath[path],
    );
    lastOpened = file;
    return file;
  }
}

void main() {
  group('SftpBrowserService.readFileAsBytes', () {
    test('stat 大小超限时在读之前就抛 PreviewTooLargeException，且不调用 readBytes', () async {
      // 内容实际 3 字节，但 stat 报 100 字节 → 超过 maxBytes=10
      final sftp = _CountingSftpClient(
        contentsByPath: {
          '/docs/README.md': Uint8List.fromList([65, 66, 67]),
        },
        sizesByPath: {'/docs/README.md': 100},
      );

      await expectLater(
        SftpBrowserService.readFileAsBytes(
          sftp,
          '/docs/README.md',
          maxBytes: 10,
        ),
        throwsA(isA<PreviewTooLargeException>()),
      );
      // 证明在读取前就已抛异常
      expect(sftp.lastOpened!.readBytesCalls, 0);
    });

    test('成功时返回 bytes，调用 file.close 但不调用 sftp.close', () async {
      final content = Uint8List.fromList([1, 2, 3, 4, 5]);
      final sftp = _CountingSftpClient(
        contentsByPath: {'/docs/README.md': content},
      );

      final result = await SftpBrowserService.readFileAsBytes(
        sftp,
        '/docs/README.md',
        maxBytes: 20,
      );

      expect(result.bytes, [1, 2, 3, 4, 5]);
      expect(result.isTruncated, isFalse);
      // 文件句柄在 finally 中一定被 close
      expect(sftp.lastOpened!.closeCalls, 1);
      // SftpClient 不 close（缓存契约，见 939a298）
      expect(sftp.closeCalls, 0);
    });

    test(
      '通过 maxBytes+1 检测截断并置 isTruncated=true（size 小于真实大小的增长中文件场景）',
      () async {
        // stat.size=4（不超过 maxBytes=4），但实际内容有 10 字节
        final sftp = _CountingSftpClient(
          contentsByPath: {
            '/docs/README.md': Uint8List.fromList([
              1,
              2,
              3,
              4,
              5,
              6,
              7,
              8,
              9,
              10,
            ]),
          },
          sizesByPath: {'/docs/README.md': 4},
        );

        final result = await SftpBrowserService.readFileAsBytes(
          sftp,
          '/docs/README.md',
          maxBytes: 4,
        );

        // 通过 readBytes(length: maxBytes+1 = 5) 会读出 5 字节
        expect(result.bytes.length, 5);
        expect(result.isTruncated, isTrue);
      },
    );

    test('stat 大小超限 → PreviewTooLargeException，且未调用 readBytes', () async {
      final sftp = _CountingSftpClient(
        contentsByPath: {
          '/docs/large.md': Uint8List.fromList([65]),
        },
        sizesByPath: {'/docs/large.md': 100},
      );

      await expectLater(
        SftpBrowserService.readFileAsBytes(
          sftp,
          '/docs/large.md',
          maxBytes: 10,
        ),
        throwsA(isA<PreviewTooLargeException>()),
      );
      expect(sftp.lastOpened!.readBytesCalls, 0);
    });

    test('非 UTF-8 字节不做解码而是原样返回', () async {
      final content = Uint8List.fromList([0xE9, 0xE8, 0x8B, 0xE7]); // 非 UTF-8 列
      final sftp = _CountingSftpClient(
        contentsByPath: {'/docs/bin.md': content},
      );

      final result = await SftpBrowserService.readFileAsBytes(
        sftp,
        '/docs/bin.md',
        maxBytes: 10,
      );

      expect(result.bytes, content);
      expect(result.isTruncated, isFalse);
    });

    test('空文件：返回空 bytes、isTruncated=false，且调用 file.close', () async {
      final sftp = _CountingSftpClient(
        contentsByPath: {'/docs/empty.md': Uint8List(0)},
      );

      final result = await SftpBrowserService.readFileAsBytes(
        sftp,
        '/docs/empty.md',
        maxBytes: 10,
      );

      expect(result.bytes, isEmpty);
      expect(result.isTruncated, isFalse);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('validatePath：绝对路径规范化后传给 open', () async {
      final sftp = _CountingSftpClient(contentsByPath: const {});

      await SftpBrowserService.readFileAsBytes(
        sftp,
        '/home/user/docs/../README.md',
        maxBytes: 10,
      );

      expect(sftp.openPaths, ['/home/user/README.md']);
    });

    test('validatePath：相对路径不被拒绝而是转为绝对路径（锁定实际代码行为）', () async {
      // 实际源码核实（已通过 `dart run` 命令验证）：validatePath 对相对路径
      // 并不抛异常拒绝，而是仅当 `p.posix.normalize` 结果不以 '/' 开头时补上 '/'
      // 使其绝对化。注释里的「只允许绝对路径」是规格意图，测试固定实现上通过
      // 绝对化兼容的行为（plan §L3 要求的路径穿越拒绝由调用方和构造器负责）。
      final sftp = _CountingSftpClient(contentsByPath: const {});

      await SftpBrowserService.readFileAsBytes(
        sftp,
        'docs/../README.md',
        maxBytes: 10,
      );

      expect(sftp.openPaths, ['/README.md']);
    });

    test('readBytes 失败时异常向上传播且保证 file.close（IO 失败）', () async {
      // 评审意见：把计划中的「超时」项替换为「IO 失败的传播」验证
      final sftp = _CountingSftpClient(
        contentsByPath: {
          '/docs/README.md': Uint8List.fromList([1, 2, 3]),
        },
        readErrorsByPath: {
          '/docs/README.md': SftpStatusError(SftpStatusCode.failure, 'boom'),
        },
      );

      await expectLater(
        SftpBrowserService.readFileAsBytes(
          sftp,
          '/docs/README.md',
          maxBytes: 10,
        ),
        throwsA(isA<SftpStatusError>()),
      );
      // 通过 finally 保证文件句柄关闭
      expect(sftp.lastOpened!.closeCalls, 1);
    });
  });

  group('SftpBrowserService.isLikelyBinary', () {
    test('首块包含 NUL 字节时判定为二进制', () {
      // "he\x00llo"（8KB 头部内包含 NUL）
      expect(
        SftpBrowserService.isLikelyBinary(
          Uint8List.fromList([104, 101, 0, 108, 108, 111]),
        ),
        isTrue,
      );
    });

    test('中文 UTF-8 文本不会被误判为二进制', () {
      final text =
          'README: 这是 MuxPod 的中文说明文档。\n'
              '这里是 Markdown 正文内容，不是二进制文件。\n' *
          5;
      expect(
        SftpBrowserService.isLikelyBinary(
          Uint8List.fromList(utf8.encode(text)),
        ),
        isFalse,
      );
    });

    test('无 NUL 的非 UTF-8 字节序列按替换字符比例判定为二进制', () {
      // 相当于 UTF-16LE BOM 的无 NUL 非法 UTF-8 序列：
      // allowMalformed 解码会产生大量 U+FFFD，使比例超过阈值。
      expect(
        SftpBrowserService.isLikelyBinary(
          Uint8List.fromList([0xFF, 0xFE, 0xFF, 0xFE, 0xFD, 0xFC]),
        ),
        isTrue,
      );
    });

    test('空字节序列不判定为二进制', () {
      expect(SftpBrowserService.isLikelyBinary(Uint8List(0)), isFalse);
    });
  });
}
