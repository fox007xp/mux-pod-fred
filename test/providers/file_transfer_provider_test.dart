import 'dart:async';

import 'package:dartssh2/dartssh2.dart'
    show SftpName, SftpFileAttrs, SftpFileMode;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/file_transfer_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
// XFile 是 cross_file 的正式类（file_picker 不再重新导出它，因此
// 通过直接依赖的 image_picker 包间接引用 cross_file）。
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_sftp_client.dart';
import '../helpers/fake_ssh_client.dart';
import '../helpers/fake_ssh_notifier.dart';

/// 测试用 [PlatformFile] 实现（内容保存在内存中）。
base class FakePlatformFile extends PlatformFile {
  @override
  final String name;

  @override
  final Uri uri;

  final Uint8List content;

  FakePlatformFile(this.name, {List<int>? content, Uri? uri})
    : content = Uint8List.fromList(content ?? const []),
      uri = uri ?? Uri.file('/local/$name');

  @override
  XFile get xFile => XFile.fromData(content, name: name);

  @override
  Future<int> length() async => content.length;

  @override
  Future<Uint8List> readAsBytes() async => content;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(content);
}

/// 读取流可由外部控制的 [PlatformFile]（用于测试取消逻辑）。
base class ControlledPlatformFile extends FakePlatformFile {
  final StreamController<Uint8List> controller = StreamController();

  ControlledPlatformFile(super.name, {super.content});

  @override
  Stream<Uint8List> readAsByteStream() => controller.stream;
}

/// 读取必然抛异常的 [PlatformFile] 测试替身。
base class ThrowingPlatformFile extends FakePlatformFile {
  ThrowingPlatformFile(super.name);

  @override
  Stream<Uint8List> readAsByteStream() =>
      Stream.error(StateError('local read failure'));
}

/// 确保异步事件循环推进到位。
Future<void> pumpEvents([int times = 8]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  ProviderContainer makeContainer(FakeSshClient sshClient) {
    final container = ProviderContainer(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('FileTransferNotifier', () {
    test('初始状态为 idle', () {
      final container = makeContainer(FakeSshClient());
      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.idle);
      expect(state.items, isEmpty);
    });

    test('prepare：无冲突也进入 confirming 的验证', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [FakePlatformFile('a.txt', content: List.filled(10, 1))],
            remoteDir: '/remote',
          );

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.confirming);
      expect(state.remoteDir, '/remote');
      expect(state.items, hasLength(1));
      expect(state.items.first.fileName, 'a.txt');
      expect(state.items.first.totalBytes, 10);
      expect(state.items.first.conflict, isFalse);
      expect(state.hasConflicts, isFalse);
    });

    test('prepare：将远端已有文件检测为冲突', () async {
      final ssh = FakeSshClient();
      ssh.sftpClient = FakeSftpClient(
        entriesByPath: {
          '/remote/a.txt': [SftpNameFactory.file('a.txt')],
        },
      );
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');

      final state = container.read(fileTransferProvider);
      expect(state.items.first.conflict, isTrue);
      expect(state.hasConflicts, isTrue);
      expect(state.conflictIndexes, [0]);
    });

    test('prepare：SSH 未连接时进入 error', () async {
      final container = ProviderContainer(
        overrides: [sshProvider.overrideWith(() => FakeSshNotifier())],
      );
      addTearDown(container.dispose);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.error);
      expect(state.errorMessage, 'ssh-not-available');
    });

    test('prepare：空列表不改变状态', () async {
      final container = makeContainer(FakeSshClient());

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [], remoteDir: '/remote');

      expect(
        container.read(fileTransferProvider).phase,
        FileTransferPhase.idle,
      );
    });

    test('start：传输单个文件后进入 completed', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [FakePlatformFile('a.bin', content: List.filled(300, 7))],
            remoteDir: '/remote',
          );
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.completed);
      expect(state.items.first.status, FileTransferItemStatus.done);
      expect(state.items.first.remotePath, '/remote/a.bin');
      expect(ssh.sftpClient.openedFiles.single.content.length, 300);
      expect(state.doneCount, 1);
    });

    test('start：冲突 + overwrite 用原名覆盖传输', () async {
      final ssh = FakeSshClient();
      ssh.sftpClient = FakeSftpClient(
        entriesByPath: {
          '/remote/a.txt': [SftpNameFactory.file('a.txt')],
        },
      );
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');
      container
          .read(fileTransferProvider.notifier)
          .setConflictResolution(0, ConflictResolution.overwrite);
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.items.first.status, FileTransferItemStatus.done);
      expect(state.items.first.remotePath, '/remote/a.txt');
    });

    test('start：冲突 + rename 用唯一名传输', () async {
      final ssh = FakeSshClient();
      ssh.sftpClient = FakeSftpClient(
        entriesByPath: {
          '/remote/a.txt': [SftpNameFactory.file('a.txt')],
        },
      );
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');
      container
          .read(fileTransferProvider.notifier)
          .setConflictResolution(0, ConflictResolution.rename);
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.items.first.status, FileTransferItemStatus.done);
      expect(
        state.items.first.remotePath,
        matches(RegExp(r'^/remote/a_\d{8}_\d{6}_[a-f0-9]{4}\.txt$')),
      );
    });

    test('start：冲突未解决（默认 prompt）时跳过该文件', () async {
      final ssh = FakeSshClient();
      ssh.sftpClient = FakeSftpClient(
        entriesByPath: {
          '/remote/a.txt': [SftpNameFactory.file('a.txt')],
        },
      );
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [FakePlatformFile('a.txt'), FakePlatformFile('b.txt')],
            remoteDir: '/remote',
          );
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.completed);
      expect(state.items[0].status, FileTransferItemStatus.skipped);
      expect(state.items[1].status, FileTransferItemStatus.done);
    });

    test('start：autoRename 设置下不询问直接重命名冲突', () async {
      final ssh = FakeSshClient();
      ssh.sftpClient = FakeSftpClient(
        entriesByPath: {
          '/remote/a.txt': [SftpNameFactory.file('a.txt')],
        },
      );
      final container = makeContainer(ssh);

      await container
          .read(settingsProvider.notifier)
          .setUploadConflictPolicy(TransferConflictPolicy.autoRename);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.items.first.status, FileTransferItemStatus.done);
      expect(state.items.first.remotePath, isNot('/remote/a.txt'));
      expect(
        state.items.first.remotePath,
        matches(RegExp(r'^/remote/a_\d{8}_\d{6}_[a-f0-9]{4}\.txt$')),
      );
    });

    test('start：传输所有多个文件（并发数 2）', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [
              FakePlatformFile('a.bin', content: List.filled(50, 1)),
              FakePlatformFile('b.bin', content: List.filled(60, 2)),
              FakePlatformFile('c.bin', content: List.filled(70, 3)),
            ],
            remoteDir: '/remote',
          );
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.completed);
      expect(state.doneCount, 3);
      expect(ssh.sftpClient.openedFiles, hasLength(3));
    });

    test('start：批次内重名时后续文件自动重命名', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [FakePlatformFile('dup.txt'), FakePlatformFile('dup.txt')],
            remoteDir: '/remote',
          );
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.doneCount, 2);
      expect(state.items[0].remotePath, '/remote/dup.txt');
      expect(state.items[1].remotePath, isNot('/remote/dup.txt'));
    });

    test('start：源错误只将对应文件置为 failed', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [
              ThrowingPlatformFile('bad.txt'),
              FakePlatformFile('ok.txt'),
            ],
            remoteDir: '/remote',
          );
      await container.read(fileTransferProvider.notifier).start();

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.completed);
      expect(state.items[0].status, FileTransferItemStatus.failed);
      expect(state.items[0].error, isStateError);
      expect(state.items[1].status, FileTransferItemStatus.done);
    });

    test('cancelFile：仅取消指定文件（skipped）', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);
      final controlled = ControlledPlatformFile('big.bin');

      await container
          .read(fileTransferProvider.notifier)
          .prepare(
            files: [controlled, FakePlatformFile('ok.txt')],
            remoteDir: '/remote',
          );
      final startFuture = container.read(fileTransferProvider.notifier).start();
      await pumpEvents();

      // 源流第一块到达后即请求取消 → 在下一块处中止传输
      controlled.controller.add(Uint8List.fromList(List.filled(10, 1)));
      await pumpEvents();
      container.read(fileTransferProvider.notifier).cancelFile(0);
      controlled.controller.add(Uint8List.fromList(List.filled(100, 2)));
      await pumpEvents();
      await controlled.controller.close();
      await startFuture;

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.completed);
      expect(state.items[0].status, FileTransferItemStatus.skipped);
      expect(state.items[1].status, FileTransferItemStatus.done);
      // 被取消文件的部分内容会被删除
      expect(ssh.sftpClient.removeCalls, contains('/remote/big.bin'));
    });

    test('cancelAll：取消整个传输', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);
      final controlled = ControlledPlatformFile('big.bin');

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [controlled], remoteDir: '/remote');
      final startFuture = container.read(fileTransferProvider.notifier).start();
      await pumpEvents();

      controlled.controller.add(Uint8List.fromList(List.filled(10, 1)));
      await pumpEvents();
      container.read(fileTransferProvider.notifier).cancelAll();
      controlled.controller.add(Uint8List.fromList(List.filled(100, 2)));
      await pumpEvents();
      await controlled.controller.close();
      await startFuture;

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.cancelled);
      expect(state.items.first.status, FileTransferItemStatus.skipped);
      expect(ssh.sftpClient.removeCalls, contains('/remote/big.bin'));
    });

    test('reset：将状态恢复为 idle', () async {
      final ssh = FakeSshClient();
      final container = makeContainer(ssh);

      await container
          .read(fileTransferProvider.notifier)
          .prepare(files: [FakePlatformFile('a.txt')], remoteDir: '/remote');
      await container.read(fileTransferProvider.notifier).start();
      container.read(fileTransferProvider.notifier).reset();

      final state = container.read(fileTransferProvider);
      expect(state.phase, FileTransferPhase.idle);
      expect(state.items, isEmpty);
    });
  });
}

/// 测试用 [SftpName] 工厂构造器。
class SftpNameFactory {
  static SftpName file(String name) => SftpName(
    filename: name,
    longname: '-rw-r--r--',
    attr: SftpFileAttrs(mode: SftpFileMode.value(0x81A4)),
  );
}
