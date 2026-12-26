import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'fake_sftp_client.dart';

void main() {
  group('FakeSftpFile', () {
    test('writeBytes: 连续调用（按 offset 顺序）时 content 会被拼接', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List(0),
      );

      final data1 = Uint8List.fromList([1, 2, 3]);
      final data2 = Uint8List.fromList([4, 5, 6, 7]);

      await file.writeBytes(data1, offset: 0);
      await file.writeBytes(data2, offset: data1.length);

      expect(file.content, [1, 2, 3, 4, 5, 6, 7]);
    });

    test('writeBytes: offset > 当前长度时用零填充扩展', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([10, 20]),
      );

      // offset=5 超过当前长度 2 → 得到 [10, 20, 0, 0, 0, 99]
      await file.writeBytes(Uint8List.fromList([99]), offset: 5);

      expect(file.content, [10, 20, 0, 0, 0, 99]);
    });

    test('read: 返回拼接后的完整 content', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([1, 2, 3, 4, 5]),
      );

      final chunks = await file.read().toList();
      final restored = Uint8List(chunks.fold<int>(0, (s, c) => s + c.length));
      var offset = 0;
      for (final c in chunks) {
        restored.setRange(offset, offset + c.length, c);
        offset += c.length;
      }

      expect(restored, [1, 2, 3, 4, 5]);
    });

    test('read: 用 offset/length 局部读取', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      );

      final chunks = await file.read(offset: 2, length: 3).toList();
      expect(chunks, [
        Uint8List.fromList([3, 4, 5]),
      ]);
    });

    test('close: 每次都计数 closeCalls（不做幂等化）', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List(0),
      );

      await file.close();
      await file.close();
      expect(file.closeCalls, 2);
    });

    test('readBytes: 全量读取（未指定 length/offset）时返回全部内容', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([1, 2, 3, 4, 5]),
      );

      expect(await file.readBytes(), [1, 2, 3, 4, 5]);
    });

    test('readBytes: 用 offset/length 局部读取', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      );

      expect(await file.readBytes(offset: 2, length: 3), [3, 4, 5]);
    });

    test('readBytes: 超过 EOF 的 offset/length 截断到末尾', () async {
      final file = FakeSftpFile(
        FakeSftpClient(contentsByPath: {'/a': Uint8List(0)}),
        Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      );

      // offset 超过末尾 → 空
      expect(await file.readBytes(offset: 10), isEmpty);
      // offset + length 超过末尾 → 读到末尾
      expect(await file.readBytes(offset: 2, length: 100), [3, 4, 5, 6, 7, 8]);
      // 未指定 length → 从 offset 读到末尾
      expect(await file.readBytes(offset: 5), [6, 7, 8]);
    });
  });
}
