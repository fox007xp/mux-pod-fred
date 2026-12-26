import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/markdown_preview_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';
import 'package:flutter_muxpod/services/ssh/ssh_connection_state.dart';

import '../helpers/fake_sftp_client.dart';
import '../helpers/fake_ssh_client.dart';
import '../helpers/fake_ssh_notifier.dart';

/// 统计 open 调用次数的 FakeSftpClient（用于验证打开前尺寸拒绝时不访问 SFTP）。
class _CountingSftpClient extends FakeSftpClient {
  int openCalls = 0;

  _CountingSftpClient({super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    openCalls++;
    return super.open(path, mode: mode);
  }
}

/// 仅让第一次 open 延迟完成的 FakeSftpClient（用于测试 _readVersion 防过期）。
class _OnceDelayedSftpClient extends FakeSftpClient {
  final Completer<void> openGate = Completer<void>();
  int openCalls = 0;

  _OnceDelayedSftpClient({super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    openCalls++;
    if (openCalls == 1) {
      await openGate.future;
    }
    return super.open(path, mode: mode);
  }
}

/// open 时抛异常的 FakeSftpClient（用于验证 IO 错误）。
class _ThrowingSftpClient extends FakeSftpClient {
  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    throw Exception('sftp io failure');
  }
}

/// 实际内容很小但 stat 报告超限的 FakeSftpClient
/// （stat 超過 → PreviewTooLargeException 验证用）。
class _StatOversizedSftpClient extends FakeSftpClient {
  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    return FakeSftpFile(
      this,
      contentsByPath[path] ?? Uint8List(0),
      size: maxPreviewBytes + 1,
    );
  }
}

/// stat() 返回大小未知（null）的 FakeSftpFile（触发截断保护的条件）。
class _UnknownSizeFile extends FakeSftpFile {
  _UnknownSizeFile(super.client, super.content);

  @override
  Future<SftpFileAttrs> stat() async {
    return SftpFileAttrs(
      mode: SftpFileMode.value(0x81A4),
      size: null,
      modifyTime: DateTime(2025, 1, 1).millisecondsSinceEpoch ~/ 1000,
    );
  }
}

/// 始终返回大小未知 FakeSftpFile 的 FakeSftpClient（用于验证 isTruncated）。
class _UnknownSizeSftpClient extends FakeSftpClient {
  _UnknownSizeSftpClient({super.contentsByPath});

  @override
  Future<SftpFile> open(
    String path, {
    SftpFileOpenMode mode = SftpFileOpenMode.read,
  }) async {
    return _UnknownSizeFile(this, contentsByPath[path] ?? Uint8List(0));
  }
}

FileEntry _mdEntry({int? size, String path = '/home/user/readme.md'}) {
  return FileEntry(
    name: path.split('/').last,
    fullPath: path,
    isDirectory: false,
    size: size,
  );
}

Uint8List _bytes(String text) => utf8.encode(text);

String _mdText() => '# Title\n\nHello **markdown**.\n\n- item1\n- item2\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer makeContainer({required FakeSshClient sshClient}) {
    final container = ProviderContainer(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
      ],
    );
    // isAutoDispose: true 的 provider 在订阅数为 0 时会被销毁，因此
    // 测试中通过 listen 保持订阅（Riverpod 标准做法）。
    container.listen(markdownPreviewProvider, (_, _) {});
    addTearDown(container.dispose);
    return container;
  }

  test('initial state uses defaults', () async {
    final container = makeContainer(sshClient: FakeSshClient());
    addTearDown(container.dispose);

    final state = container.read(markdownPreviewProvider);
    expect(state.path, '');
    expect(state.content, '');
    expect(state.isLoading, isFalse);
    expect(state.error, isNull);
    expect(state.isTooLarge, isFalse);
    expect(state.isBinary, isFalse);
    expect(state.isTruncated, isFalse);
    expect(state.size, isNull);
  });

  test('load loads and decodes markdown text', () async {
    final sftpClient = FakeSftpClient(
      contentsByPath: {'/home/user/readme.md': _bytes(_mdText())},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry());

    final state = container.read(markdownPreviewProvider);
    expect(state.path, '/home/user/readme.md');
    expect(state.content, _mdText());
    expect(state.isLoading, isFalse);
    expect(state.error, isNull);
    expect(state.isBinary, isFalse);
    expect(state.isTooLarge, isFalse);
  });

  test(
    'load decodes japanese utf8 text without false binary detection',
    () async {
      const cnText = '# 中文标题\n\n这是一段测试正文。\n- 列表项\n';
      final sftpClient = FakeSftpClient(
        contentsByPath: {'/home/user/readme.md': _bytes(cnText)},
      );
      final sshClient = FakeSshClient()..sftpClient = sftpClient;
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      await container
          .read(markdownPreviewProvider.notifier)
          .load(connectionId: 'conn1', entry: _mdEntry());

      final state = container.read(markdownPreviewProvider);
      expect(state.isBinary, isFalse);
      expect(state.content, cnText);
    },
  );

  test('load detects binary content and does not decode', () async {
    // 首块（8KB）内含 NUL 字节的伪 .md 文件
    final binary = Uint8List.fromList([
      ...utf8.encode('# fake md\n'),
      0x00,
      0x01,
      0x02,
      0x03,
    ]);
    final sftpClient = FakeSftpClient(
      contentsByPath: {'/home/user/readme.md': binary},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry());

    final state = container.read(markdownPreviewProvider);
    expect(state.isBinary, isTrue);
    expect(state.content, isEmpty); // 不会被解码
    expect(state.isLoading, isFalse);
    expect(state.error, isNull);
  });

  test(
    'load rejects entry.size over maxPreviewBytes without sftp access',
    () async {
      final sftpClient = _CountingSftpClient(
        contentsByPath: {'/home/user/readme.md': _bytes(_mdText())},
      );
      final sshClient = FakeSshClient()..sftpClient = sftpClient;
      final container = makeContainer(sshClient: sshClient);
      addTearDown(container.dispose);

      const oversize = maxPreviewBytes + 1; // 21MB 相当
      await container
          .read(markdownPreviewProvider.notifier)
          .load(
            connectionId: 'conn1',
            entry: _mdEntry(size: oversize),
          );

      final state = container.read(markdownPreviewProvider);
      expect(state.isTooLarge, isTrue);
      expect(state.isLoading, isFalse);
      expect(state.error, isNull);
      expect(state.content, isEmpty);
      expect(state.size, (oversize / (1024 * 1024)).ceil()); // 21
      expect(sftpClient.openCalls, 0); // 完全不触碰 SFTP（H-3）
    },
  );

  test('load sets isTooLarge when stat().size exceeds limit', () async {
    // entry.size 未知（null），但 open 后的 stat 报告大小超过 20MB
    final sftpClient = _StatOversizedSftpClient();
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry()); // size 不明

    final state = container.read(markdownPreviewProvider);
    expect(state.isTooLarge, isTrue);
    expect(state.isLoading, isFalse);
    expect(state.error, isNull);
    expect(state.size, ((maxPreviewBytes + 1) / (1024 * 1024)).ceil()); // 21
  });

  test('load reports isTruncated for unknown-size oversized file', () async {
    // 20MB+1 字节（填充 'a'）。stat 返回大小未知 → 截断保护触发
    final bigContent = Uint8List(maxPreviewBytes + 1)
      ..fillRange(0, maxPreviewBytes + 1, 0x61);
    final sftpClient = _UnknownSizeSftpClient(
      contentsByPath: {'/home/user/readme.md': bigContent},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry()); // size 不明

    final state = container.read(markdownPreviewProvider);
    expect(state.isTruncated, isTrue);
    expect(state.isTooLarge, isFalse);
    expect(state.isBinary, isFalse);
    expect(state.content.length, maxPreviewBytes + 1);
  });

  test('load catches sftp io error and sets mdLoadFailed', () async {
    final sftpClient = _ThrowingSftpClient();
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry());

    final state = container.read(markdownPreviewProvider);
    expect(state.error, isNotNull);
    expect(state.error, contains('sftp io failure')); // 包装为 mdLoadFailed
    expect(state.isLoading, isFalse);
    expect(state.isTooLarge, isFalse);
  });

  test('_readVersion discards stale results on consecutive loads', () async {
    final sftpClient = _OnceDelayedSftpClient(
      contentsByPath: {'/home/user/readme.md': _bytes('# slow\n')},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    final notifier = container.read(markdownPreviewProvider.notifier);

    // 第 1 次：open 延迟 → 之后变为过期
    final firstLoad = notifier.load(connectionId: 'conn1', entry: _mdEntry());
    // 第 2 次：立即完成（胜出）
    sftpClient.contentsByPath['/home/user/readme.md'] = _bytes('# fast\n');
    await notifier.load(connectionId: 'conn1', entry: _mdEntry());

    // 释放第 1 次（过期，应被丢弃）
    sftpClient.openGate.complete();
    await firstLoad;

    final state = container.read(markdownPreviewProvider);
    expect(state.content, '# fast\n');
    expect(state.content, isNot(contains('slow')));
    expect(state.isLoading, isFalse);
  });

  test('connection loss sets mdSshLost error', () async {
    final sftpClient = FakeSftpClient(
      contentsByPath: {'/home/user/readme.md': _bytes(_mdText())},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    final container = makeContainer(sshClient: sshClient);
    addTearDown(container.dispose);

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry());

    sshClient.setConnected(SshConnectionState.disconnected);
    await Future<void>.delayed(Duration.zero);

    final state = container.read(markdownPreviewProvider);
    expect(state.error, 'SSH connection lost'); // mdSshLost，测试环境为英文（en）
    expect(state.isLoading, isFalse);
  });

  test('dispose cancels connection subscription', () async {
    final sftpClient = FakeSftpClient(
      contentsByPath: {'/home/user/readme.md': _bytes(_mdText())},
    );
    final sshClient = FakeSshClient()..sftpClient = sftpClient;
    // 因测试需要手动 dispose，不用 makeContainer 而直接构造容器
    final container = ProviderContainer(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: sshClient)),
      ],
    );
    container.listen(markdownPreviewProvider, (_, _) {});

    await container
        .read(markdownPreviewProvider.notifier)
        .load(connectionId: 'conn1', entry: _mdEntry());

    container.dispose();

    // 只要已取消订阅，即使在 dispose 后再调用 setConnected 也不会抛异常
    // （若漏取消订阅，listener 会尝试写入已销毁的 state 而抛异常）
    sshClient.setConnected(SshConnectionState.disconnected);
    await Future<void>.delayed(Duration.zero);
  });
}
