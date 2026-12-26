import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'persistent_shell.dart';
import 'ssh_managed_pty.dart';

/// 资源生命周期的唯一持有者。
///
/// SSHClient / SSHSocket / SSHSession / SftpClient / ManagedPty / stream 订阅 /
/// 统一执行两条持久 shell 的 attach、获取、cleanup、dispose。
/// 协作者（connector / shell_manager 等）把创建的资源
/// 通过 [attachConnection] 等注册到这里，由 [disposeAll] 结束
/// 生命周期（相当于 HEAD 的 `SshClient._cleanup`。keep-alive 的停止在 facade 侧）。
class SshResourceManager {
  SSHClient? _client;
  SSHSocket? _socket;
  SSHSession? _session;
  SftpClient? _cachedSftp;
  ManagedPtyProcess? _managedPty;
  StreamSubscription<Uint8List>? _stdoutSubscription;
  StreamSubscription<Uint8List>? _stderrSubscription;
  PersistentShell? _persistentShell;
  PersistentShell? _inputShell;
  final List<SSHClient> _jumpClients = <SSHClient>[];

  /// SSH transport 本体。
  SSHClient? get client => _client;

  /// 连接 socket。
  SSHSocket? get socket => _socket;

  /// 交互式 shell session。
  SSHSession? get session => _session;

  /// SFTP 缓存。
  SftpClient? get cachedSftp => _cachedSftp;

  /// 轮询用的持久 shell。
  PersistentShell? get persistentShell => _persistentShell;

  /// 输入专用的持久 shell。
  PersistentShell? get inputShell => _inputShell;

  /// 注册连接资源（socket / client）。
  void attachConnection({
    required SSHSocket socket,
    required SSHClient client,
  }) {
    _socket = socket;
    _client = client;
  }

  /// 注册跳板机的 SSHClient 集合（按链顺序）。
  ///
  /// facade 在与 attachConnection 相同的位置（等待 target 认证之前，M5）
  /// 调用。这样 target 认证失败时 [disposeAll] 也能
  /// 关闭 jump（所有 disconnect 路径必经的唯一清理点）。
  void attachJumpClients(List<SSHClient> clients) {
    _jumpClients
      ..clear()
      ..addAll(clients);
  }

  /// 已注册的跳板机 SSHClient 集合（按链顺序，防御性拷贝）。
  List<SSHClient> get jumpClients => List.unmodifiable(_jumpClients);

  /// 注册交互式 shell session 与 stream 订阅。
  void attachSession(
    SSHSession session,
    StreamSubscription<Uint8List> stdoutSubscription,
    StreamSubscription<Uint8List> stderrSubscription,
  ) {
    _session = session;
    _stdoutSubscription = stdoutSubscription;
    _stderrSubscription = stderrSubscription;
  }

  /// 注册轮询用的持久 shell。
  void attachPollingShell(PersistentShell? shell) {
    _persistentShell = shell;
  }

  /// 注册输入专用的持久 shell。
  void attachInputShell(PersistentShell? shell) {
    _inputShell = shell;
  }

  /// 注册 SFTP 缓存（传 null 即禁用）。
  void attachCachedSftp(SftpClient? client) {
    _cachedSftp = client;
  }

  /// 注册 managed PTY。
  void attachManagedPty(ManagedPtyProcess process) {
    _managedPty = process;
  }

  /// 取出 managed PTY 并置为 null（用于重复 start 时的 close）。
  ManagedPtyProcess? takeManagedPty() {
    final process = _managedPty;
    _managedPty = null;
    return process;
  }

  /// 清理全部资源（相当于 HEAD 的 `SshClient._cleanup`）。
  Future<void> disposeAll() async {
    // 禁用 SFTP 缓存
    _cachedSftp?.close();
    _cachedSftp = null;

    // 释放持久 shell
    await _persistentShell?.dispose();
    _persistentShell = null;
    await _inputShell?.dispose();
    _inputShell = null;

    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;

    _session?.close();
    _session = null;

    // 确保 managed PTY（hidden herdr TUI）也被结束（批准条件 9）。
    final managedPty = _managedPty;
    _managedPty = null;
    if (managedPty != null) {
      await managedPty.close();
    }

    _client?.close();
    _client = null;

    _socket?.close();
    _socket = null;

    // 从后往前 close 跳板机（在 close target 之后，MR-2/M5）。
    // jump client 的 close 在 dartssh2 上是 transport close → 中间的
    // forward channel 也会关闭。
    for (final jump in _jumpClients.reversed) {
      jump.close();
    }
    _jumpClients.clear();
  }
}
