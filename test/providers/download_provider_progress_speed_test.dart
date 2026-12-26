// P5：downloadProvider 测试（拆分后的职责：fraction 进度与 speedLabel（注入时钟与节流））。
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';

import 'helpers/download_provider_test_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final scope = DownloadProviderTmpScope();
  late Directory tmp;

  setUp(() {
    scope.setUp();
    tmp = scope.tmp;
  });
  tearDown(scope.tearDown);

  group('downloadProvider', () {
    test('fraction：已知大小时显示部分进度（0<f<1），未知大小（stat 失败）时为 null', () async {
      // 已知文件大小（300B，2 个分块已反映到 100B 的状态）。
      final gate = Completer<void>();
      final sftpKnown = TestSftpClient(
        contentsByPath: {
          '/remote/k.bin': Uint8List.fromList(List.generate(300, (i) => i)),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftpKnown;
      final container = makeDownloadProviderContainer(sshClient: sshClient);
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      final reached100 = Completer<void>();
      final sub = container.listen<DownloadState>(downloadProvider, (
        prev,
        next,
      ) {
        if (!reached100.isCompleted &&
            next.items.isNotEmpty &&
            next.items[0].bytesReceived >= 100) {
          reached100.complete();
        }
      });
      final downloadFuture = notifier.startDownloads([
        entry('/remote/k.bin', size: 300),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;

      final mid = container.read(downloadProvider);
      expect(mid.items[0].totalBytes, 300);
      expect(mid.fraction, isNotNull);
      expect(mid.fraction, closeTo(100 / 300, 0.001));
      gate.complete();
      await downloadFuture;
      sub.close();
      expect(container.read(downloadProvider).phase, DownloadPhase.completed);

      // 大小未知（stat 失败）：fraction == null（显示不确定进度）。
      final sftpUnknown = TestSftpClient(
        contentsByPath: {
          '/remote/u.bin': Uint8List.fromList(List.generate(50, (i) => i)),
        },
        failStatFor: {'/remote/u.bin'},
      );
      sshClient.sftpClient = sftpUnknown;
      await notifier.startDownloads([
        entry('/remote/u.bin'),
      ], FakeDownloadDestination(tmp.path));
      final done = container.read(downloadProvider);
      expect(done.items[0].totalBytes, 0); // 未知
      expect(done.fraction, isNull);
      expect(done.items[0].bytesReceived, 50);
      expect(done.phase, DownloadPhase.completed);
    });

    test('speedLabel：100ms 节流 + TransferSpeedEma（注入时钟）', () async {
      var now = DateTime(2026, 1, 1);
      final gate = Completer<void>();
      final sftp = TestSftpClient(
        contentsByPath: {
          '/remote/s.bin': Uint8List.fromList(List.generate(200, (i) => i)),
        },
        emitChunkSize: 100,
        beforeEmit: (i) async {
          if (i == 1) await gate.future;
        },
      );
      final sshClient = FakeSshClient()..sftpClient = sftp;
      final container = makeDownloadProviderContainer(
        sshClient: sshClient,
        clock: () => now,
      );
      addTearDown(container.dispose);
      final notifier = container.read(downloadProvider.notifier);

      final reached100 = Completer<void>();
      final sub = container.listen<DownloadState>(downloadProvider, (
        prev,
        next,
      ) {
        if (!reached100.isCompleted &&
            next.items.isNotEmpty &&
            next.items[0].bytesReceived >= 100) {
          reached100.complete();
        }
      });

      final downloadFuture = notifier.startDownloads([
        entry('/remote/s.bin', size: 200),
      ], FakeDownloadDestination(tmp.path));
      await reached100.future;
      // 第 1 次采样：EMA 初值为 0 → '0.0 B/s'。
      expect(container.read(downloadProvider).speedLabel, '0.0 B/s');

      // 前进 200ms 后流入第 2 个分块 → 100B / 0.2s = 500 B/s。
      now = now.add(const Duration(milliseconds: 200));
      gate.complete();
      await downloadFuture;

      final state = container.read(downloadProvider);
      expect(state.speedLabel, '500.0 B/s');
      expect(state.phase, DownloadPhase.completed);
      expect(state.items[0].bytesReceived, 200);
      expect(sftp.closeCalls, 0);
      sub.close();
    });
  });
}
