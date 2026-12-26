import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/sftp/sftp_service.dart';
import 'package:flutter_muxpod/services/sftp/transfer_progress.dart';

import '../../helpers/fake_sftp_client.dart';

/// 确保异步事件链（StreamController → SftpFileWriter）推进到位。
Future<void> pumpEvents([int times = 8]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('SftpService', () {
    group('sanitizeFilename', () {
      test('字母数字原样保留', () {
        expect(SftpService.sanitizeFilename('hello123'), 'hello123');
      });

      test('点、下划线、连字符原样保留', () {
        expect(SftpService.sanitizeFilename('my-file_v2.0'), 'my-file_v2.0');
      });

      test('空格替换为下划线', () {
        expect(SftpService.sanitizeFilename('my file name'), 'my_file_name');
      });

      test('非 ASCII 多字节字符替换为下划线', () {
        expect(SftpService.sanitizeFilename('中文文档.png'), '____.png');
      });

      test('特殊字符替换为下划线', () {
        expect(SftpService.sanitizeFilename('file@#\$%&.txt'), 'file_____.txt');
      });

      test('路径穿越字符会被清理', () {
        expect(
          SftpService.sanitizeFilename('../../../etc/passwd'),
          '.._.._.._etc_passwd',
        );
      });

      test('空字符串返回 unnamed', () {
        expect(SftpService.sanitizeFilename(''), 'unnamed');
      });

      test('纯字母数字字符串不变', () {
        expect(SftpService.sanitizeFilename('ABCdef123'), 'ABCdef123');
      });
    });

    group('generateFilename', () {
      test('生成带前缀和扩展名的文件名', () {
        final result = SftpService.generateFilename('img_', 'png');
        expect(result, startsWith('img_'));
        expect(result, endsWith('.png'));
      });

      test('带点扩展名也能正确处理', () {
        final result = SftpService.generateFilename('photo', '.jpg');
        expect(result, endsWith('.jpg'));
        expect(result, startsWith('photo'));
      });

      test('生成的文件名是唯一的', () {
        final results = <String>{};
        for (var i = 0; i < 10; i++) {
          results.add(SftpService.generateFilename('test', 'png'));
        }
        // 包含缩短后的 4 位 UUID，因此大概率唯一
        expect(results.length, greaterThan(1));
      });

      test('时间戳部分为 YYYYMMDD_HHMMSS 格式', () {
        final result = SftpService.generateFilename('img_', 'png');
        // img_YYYYMMDD_HHMMSS_xxxx.png 格式
        final regex = RegExp(r'^img_\d{8}_\d{6}_[a-f0-9]{4}\.png$');
        expect(regex.hasMatch(result), isTrue);
      });

      test('前缀中的特殊字符会被清理', () {
        final result = SftpService.generateFilename('my file', 'txt');
        expect(result, startsWith('my_file'));
        expect(result, endsWith('.txt'));
      });
    });

    group('generateUniqueName（#41）', () {
      test('基于原名并保留扩展名生成唯一文件名', () {
        final result = SftpService.generateUniqueName('report.pdf');
        expect(
          result,
          matches(RegExp(r'^report_\d{8}_\d{6}_[a-f0-9]{4}\.pdf$')),
        );
      });

      test('原始文件名原样保留', () {
        final result = SftpService.generateUniqueName('中文文档.txt');
        expect(result, startsWith('中文文档_'));
        expect(result, endsWith('.txt'));
      });

      test('无扩展名的文件名也能处理', () {
        final result = SftpService.generateUniqueName('README');
        expect(result, matches(RegExp(r'^README_\d{8}_\d{6}_[a-f0-9]{4}$')));
      });

      test('含路径分隔符的名字只使用 basename', () {
        final result = SftpService.generateUniqueName('/local/dir/画像.png');
        expect(result, startsWith('画像_'));
        expect(result, endsWith('.png'));
      });

      test('生成的名字是唯一的', () {
        final results = <String>{
          for (var i = 0; i < 10; i++) SftpService.generateUniqueName('a.txt'),
        };
        expect(results.length, greaterThan(1));
      });
    });

    group('safeRemotePath（#41）', () {
      test('拼接目录名与文件名', () {
        expect(
          SftpService.safeRemotePath('/tmp/muxpod', 'a.txt'),
          '/tmp/muxpod/a.txt',
        );
      });

      test('带末尾斜杠的目录也能正确拼接', () {
        expect(
          SftpService.safeRemotePath('/tmp/muxpod/', 'a.txt'),
          '/tmp/muxpod/a.txt',
        );
      });

      test('路径穿越（../）通过 basename 去除', () {
        expect(
          SftpService.safeRemotePath('/remote', '../../../etc/passwd'),
          '/remote/passwd',
        );
      });

      test('绝对路径形式的文件名也只使用 basename', () {
        expect(
          SftpService.safeRemotePath('/remote', '/etc/shadow'),
          '/remote/shadow',
        );
      });

      test('中文文件名原样保留', () {
        expect(
          SftpService.safeRemotePath('/remote', '中文文档.png'),
          '/remote/中文文档.png',
        );
      });

      test('拼接根目录也能正常工作', () {
        expect(SftpService.safeRemotePath('/', 'a.txt'), '/a.txt');
      });
    });

    group('remoteFileExists（#41）', () {
      test('路径存在返回 true', () async {
        final fake = FakeSftpClient();
        expect(await SftpService.remoteFileExists(fake, '/'), isTrue);
      });

      test('路径不存在返回 false（捕获 SftpStatusError）', () async {
        final fake = FakeSftpClient();
        expect(
          await SftpService.remoteFileExists(fake, '/remote/none.txt'),
          isFalse,
        );
      });
    });

    group('uploadStream（#41）', () {
      late SftpService service;
      late FakeSftpClient fake;

      setUp(() {
        service = SftpService();
        fake = FakeSftpClient();
      });

      Uint8List bytes(int length, {int fill = 0x41}) =>
          Uint8List.fromList(List.filled(length, fill));

      test('写入所有分块并返回结果', () async {
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: Stream.value(bytes(300)),
          totalBytes: 300,
          chunkSize: 100,
        );

        expect(result.remotePath, '/remote/a.bin');
        expect(result.bytesWritten, 300);
        expect(fake.openedFiles.single.content.length, 300);
        // 成功时不会执行部分文件删除
        expect(fake.removeCalls, isEmpty);
      });

      test('无节流进度随 doneBytes 增长且终值等于总量', () async {
        final progressList = <TransferProgress>[];
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: Stream.value(bytes(300)),
          totalBytes: 300,
          chunkSize: 100,
          progressInterval: Duration.zero,
          onProgress: progressList.add,
        );

        expect(result.bytesWritten, 300);
        // 16KB 切分的 acked 进度被多次通知
        expect(progressList.length, greaterThan(1));
        var previous = 0;
        for (final p in progressList) {
          expect(p.doneBytes, greaterThanOrEqualTo(previous));
          expect(p.totalBytes, 300);
          previous = p.doneBytes;
        }
        expect(progressList.last.doneBytes, 300);
      });

      test('默认节流（100ms）在高速传输时抑制通知', () async {
        final progressList = <TransferProgress>[];
        await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: Stream.value(bytes(300)),
          totalBytes: 300,
          chunkSize: 100,
          onProgress: progressList.add,
        );

        // 只通知首次和最后一次（强制通知）。中间的 16KB 进度通知被节流抑制。
        expect(progressList.length, lessThanOrEqualTo(3));
        expect(progressList.first.doneBytes, greaterThan(0));
        expect(progressList.last.doneBytes, 300);
        expect(progressList.last.bytesPerSec, greaterThanOrEqualTo(0));
      });

      test('大小未知（totalBytes=0）也能完成传输', () async {
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: Stream.value(bytes(50)),
          totalBytes: 0,
          chunkSize: 100,
        );

        expect(result.bytesWritten, 50);
      });

      test('处理空文件（空流）', () async {
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'empty.bin',
          source: const Stream.empty(),
          totalBytes: 0,
          chunkSize: 100,
        );

        expect(result.bytesWritten, 0);
        expect(result.remotePath, '/remote/empty.bin');
        expect(fake.removeCalls, isEmpty);
      });

      test('传输中途取消会删除部分文件并抛异常', () async {
        final controller = StreamController<Uint8List>();
        final token = TransferCancelToken();

        final future = service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: controller.stream,
          totalBytes: 300,
          chunkSize: 100,
          cancelToken: token,
        );
        final expectation = expectLater(
          future,
          throwsA(isA<TransferCancelledException>()),
        );

        await pumpEvents();
        controller.add(bytes(60));
        await pumpEvents();
        token.cancel();
        controller.add(bytes(240));
        await pumpEvents();
        await controller.close();

        await expectation;
        expect(fake.removeCalls, contains('/remote/a.bin'));
      });

      test('源流错误会被 rethrow 并删除部分文件', () async {
        final controller = StreamController<Uint8List>();
        final future = service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: controller.stream,
          totalBytes: 300,
          chunkSize: 100,
        );
        final expectation = expectLater(future, throwsStateError);

        await pumpEvents();
        controller.add(bytes(50));
        controller.addError(StateError('local read failure'));
        await controller.close();
        await pumpEvents();

        await expectation;
        expect(fake.removeCalls, contains('/remote/a.bin'));
      });

      test('中文文件名不做清理直接保留', () async {
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: '中文文档.png',
          source: Stream.value(bytes(10)),
          totalBytes: 10,
          chunkSize: 100,
        );

        expect(result.remotePath, '/remote/中文文档.png');
      });

      test('文件名的路径穿越由 basename 防护', () async {
        final result = await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: '../../etc/passwd',
          source: Stream.value(bytes(10)),
          totalBytes: 10,
          chunkSize: 100,
        );

        expect(result.remotePath, '/remote/passwd');
      });

      test('不 close SftpClient（禁止 close 契约）', () async {
        await service.uploadStream(
          sftp: fake,
          remoteDir: '/remote',
          filename: 'a.bin',
          source: Stream.value(bytes(10)),
          totalBytes: 10,
          chunkSize: 100,
        );

        expect(fake.closeCalls, 0);
      });
    });

    group('upload（现有 API，委托给 uploadStream）', () {
      late SftpService service;
      late FakeSftpClient fake;

      setUp(() {
        service = SftpService();
        fake = FakeSftpClient();
      });

      test('上传全部字节并按 0.0~1.0 通知进度', () async {
        final progressList = <double>[];
        final result = await service.upload(
          sftp: fake,
          remoteDir: '/tmp/muxpod',
          filename: 'img_20260403_143025_a3f2.png',
          bytes: Uint8List.fromList(List.filled(300, 1)),
          onProgress: progressList.add,
        );

        expect(result.remotePath, '/tmp/muxpod/img_20260403_143025_a3f2.png');
        expect(result.bytesWritten, 300);
        expect(fake.openedFiles.single.content.length, 300);
        expect(progressList, isNotEmpty);
        expect(progressList.last, 1.0);
        for (final p in progressList) {
          expect(p, inInclusiveRange(0.0, 1.0));
        }
      });
    });
  });
}
