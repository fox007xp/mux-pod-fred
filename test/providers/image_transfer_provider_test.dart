import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/image_transfer_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/services/ssh/ssh_connection_state.dart';
import 'package:flutter_muxpod/widgets/image_transfer_confirm_dialog.dart';

import '../helpers/fake_settings_notifier.dart';
import '../helpers/fake_sftp_client.dart';
import '../helpers/fake_ssh_client.dart';
import '../helpers/fake_ssh_notifier.dart';

/// 将 [ImageTransferNotifier] 直接置于确认状态（phase=confirming）的测试子类。
///
/// 为走真实 SFTP 路径（SftpService.upload → FakeSftpClient），
/// 不使用 terminal_test_scaffold 中绕过真实 SFTP 的 FakeImageTransferNotifier。
class _TestImageTransferNotifier extends ImageTransferNotifier {
  void setConfirming({
    required Uint8List bytes,
    required String name,
    required String remotePath,
  }) {
    state = ImageTransferState(
      phase: ImageTransferPhase.confirming,
      pickedImageBytes: bytes,
      pickedImageName: name,
      pendingRemotePath: remotePath,
    );
  }
}

/// 扩展 [FakeSftpClient]，记录 open() 创建的 [FakeSftpFile] 的测试客户端。
///
/// 用于验证成功路径下「文件句柄正常 close（closeCalls==1）」，
/// 因此公开最后一次 open 的 [FakeSftpFile]。
class _RecordingSftpClient extends FakeSftpClient {
  FakeSftpFile? lastOpened;

  _RecordingSftpClient({super.contentsByPath, super.homeDirectory});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    final file = await super.open(path, mode: mode) as FakeSftpFile;
    lastOpened = file;
    return file;
  }
}

/// 通过让 open() 抛异常使 upload 失败的测试客户端。
class _ThrowingSftpClient extends FakeSftpClient {
  _ThrowingSftpClient({super.contentsByPath, super.homeDirectory});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    throw SftpStatusError(SftpStatusCode.failure, 'boom');
  }
}

ImageTransferOptions _originalOptions({
  String remotePath = '/tmp/muxpod/img.png',
}) {
  return ImageTransferOptions(
    remotePath: remotePath,
    outputFormat: 'original',
    jpegQuality: 85,
    resizePreset: ImageResizePreset.original,
    customMaxWidth: 0,
    customMaxHeight: 0,
    pathFormat: 'default',
    autoEnter: false,
    bracketedPaste: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer makeContainer({required FakeSshClient sshClient}) {
    return ProviderContainer(
      overrides: [
        // 注入 FakeSshClient，接线与既有 file_browser_provider_test 一致。
        sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
        settingsProvider.overrideWith(FakeSettingsNotifier.new),
        imageTransferProvider.overrideWith(_TestImageTransferNotifier.new),
      ],
    );
  }

  group('image_transfer_provider', () {
    test('上传成功：客户端 closeCalls==0、文件句柄 closeCalls==1', () async {
      final sshClient = FakeSshClient();
      // 配置上传目录可 stat 成功、open 返回内容。
      final sftp = _RecordingSftpClient(
        homeDirectory: '/tmp/muxpod',
        contentsByPath: {'/tmp/muxpod/img.png': Uint8List(0)},
      );
      sshClient.sftpClient = sftp;
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      final notifier =
          container.read(imageTransferProvider.notifier)
              as _TestImageTransferNotifier;
      notifier.setConfirming(
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        name: 'img.png',
        remotePath: '/tmp/muxpod/img.png',
      );

      final result = await notifier.confirmAndUpload(
        options: _originalOptions(),
      );

      expect(result, '/tmp/muxpod/img.png');
      expect(notifier.state.phase, ImageTransferPhase.completed);
      // 客户端禁止 close 契约：不调用 sftp.close()。
      expect(sftp.closeCalls, 0);
      // 文件句柄正常 close（在 SftpService.upload 的 finally 中调用 1 次）。
      expect(sftp.lastOpened, isNotNull);
      expect(sftp.lastOpened!.closeCalls, 1);
    });

    test('连续上传也保持客户端 closeCalls==0', () async {
      final sshClient = FakeSshClient();
      final sftp = _RecordingSftpClient(
        homeDirectory: '/tmp/muxpod',
        contentsByPath: {'/tmp/muxpod/a.png': Uint8List(0)},
      );
      sshClient.sftpClient = sftp;
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      final notifier =
          container.read(imageTransferProvider.notifier)
              as _TestImageTransferNotifier;

      for (var i = 0; i < 2; i++) {
        notifier.setConfirming(
          bytes: Uint8List.fromList([i + 1]),
          name: 'a.png',
          remotePath: '/tmp/muxpod/a.png',
        );
        await notifier.confirmAndUpload(options: _originalOptions());
        // 进入 completed 后可通过 reset 继续下一次
        expect(notifier.state.phase, ImageTransferPhase.completed);
        notifier.reset();
      }

      expect(sftp.closeCalls, 0);
    });

    test('上传失败：部分文件清理（记录 removeCalls）且客户端 closeCalls==0', () async {
      final sshClient = FakeSshClient();
      final failingClient = _ThrowingSftpClient(
        homeDirectory: '/tmp/muxpod',
        contentsByPath: {'/tmp/muxpod/img.png': Uint8List(0)},
      );
      sshClient.sftpClient = failingClient;
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      final notifier =
          container.read(imageTransferProvider.notifier)
              as _TestImageTransferNotifier;
      notifier.setConfirming(
        bytes: Uint8List.fromList([9, 9]),
        name: 'img.png',
        remotePath: '/tmp/muxpod/img.png',
      );

      final result = await notifier.confirmAndUpload(
        options: _originalOptions(),
      );

      expect(result, isNull);
      expect(notifier.state.phase, ImageTransferPhase.error);
      expect(failingClient.closeCalls, 0);
      // SftpService.upload 的 catch 调用 remove 清理部分文件。
      expect(failingClient.removeCalls, contains('/tmp/muxpod/img.png'));
    });

    test('SSH 未连接：切换到 error 且 closeCalls==0', () async {
      final sshClient = FakeSshClient();
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      // 设为未连接状态。
      sshClient.setConnected(SshConnectionState.disconnected);

      final notifier =
          container.read(imageTransferProvider.notifier)
              as _TestImageTransferNotifier;
      notifier.setConfirming(
        bytes: Uint8List.fromList([1]),
        name: 'img.png',
        remotePath: '/tmp/muxpod/img.png',
      );

      final result = await notifier.confirmAndUpload(
        options: _originalOptions(),
      );

      expect(result, isNull);
      expect(notifier.state.phase, ImageTransferPhase.error);
      expect(sshClient.sftpClient.closeCalls, 0);
    });
  });
}
