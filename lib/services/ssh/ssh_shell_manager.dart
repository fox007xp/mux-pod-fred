import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import 'persistent_shell.dart';

/// 两条持久 shell（轮询用与输入专用）的创建、启动与重启管理者。
///
/// 新建或重启得到的 shell 通过 attach 闭包登记到 [SshResourceManager]
///（资源释放由 resource manager 的 disposeAll 统一负责）。重启回调
///（onInputShellRebooted）通过闭包读取门面可变字段的最新值，
/// 因此设置变更后也能自动跟随。
class SshShellManager {
  SshShellManager({
    required this.client,
    required this.isConnected,
    required this.pollingShell,
    required this.inputShell,
    required this.persistentShellFactory,
    required this.l10n,
    required this.attachPollingShell,
    required this.attachInputShell,
    required this.onInputShellRebooted,
  });

  /// SSH 传输主体（返回当前实例的闭包）。
  final SSHClient? Function() client;

  /// 是否已连接（返回当前状态的闭包）。
  final bool Function() isConnected;

  /// 当前的轮询用 shell（返回当前实例的闭包）。
  final PersistentShell? Function() pollingShell;

  /// 当前的输入专用 shell（返回当前实例的闭包）。
  final PersistentShell? Function() inputShell;

  /// 持久 shell 创建函数（供测试注入）。
  final Future<PersistentShell?> Function(SSHClient client)?
  persistentShellFactory;

  /// 本地化字符串获取器（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// 轮询用 shell 的注册目标。
  final void Function(PersistentShell?) attachPollingShell;

  /// 输入专用 shell 的注册目标。
  final void Function(PersistentShell?) attachInputShell;

  /// 输入 shell 重启事件的通知回调（返回当前回调的闭包）。
  final void Function()? Function() onInputShellRebooted;

  /// 启动持久 shell（相当于 HEAD 的 `SshClient._startPersistentShell`）。
  ///
  /// 并行启动轮询与输入两个通道，避免拉长连接耗时。
  /// 任意一个启动失败都不影响连接本身，对应功能会回退到 exec()。
  Future<void> startShells() async {
    if (client() == null) return;

    final shells = await Future.wait([_tryStartShell(), _tryStartShell()]);
    attachPollingShell(shells[0]);
    attachInputShell(shells[1]);
    // 输入 shell 恢复后通知 tmux 侧（如重设 restore trap 等）
    // inventory: SSH-LIFE-004
    onInputShellRebooted()?.call();
  }

  // inventory: SSH-LIFE-002
  /// 启动单个持久 shell，失败时返回 null（不抛异常）。
  Future<PersistentShell?> _tryStartShell() async {
    final sshClient = client();
    if (sshClient == null) return null;
    try {
      final factory = persistentShellFactory;
      if (factory != null) return await factory(sshClient);
      final shell = PersistentShell(sshClient, l10n: l10n());
      await shell.start();
      return shell;
    } catch (_) {
      return null;
    }
  }

  // inventory: SSH-028
  // inventory: LEGACY-0152
  /// 重启持久 shell（相当于 HEAD 的 `SshClient.restartPersistentShell`）。
  Future<void> restartPolling() async {
    if (client() == null || !isConnected()) return;
    try {
      await pollingShell()?.dispose();
    } catch (_) {
      // 忽略 dispose 失败，继续尝试重建
    }
    attachPollingShell(await _tryStartShell());
  }

  // inventory: SSH-LIFE-003
  // inventory: LEGACY-0153
  /// 重启输入专用 shell（用于发送失败后的自我恢复，相当于 HEAD 的
  /// `SshClient.restartInputShell`）。
  Future<void> restartInput() async {
    if (client() == null || !isConnected()) return;
    try {
      await inputShell()?.dispose();
    } catch (_) {
      // 忽略 dispose 失败，继续尝试重建
    }
    attachInputShell(await _tryStartShell());
    // 输入 shell 恢复后通知 tmux 侧
    onInputShellRebooted()?.call();
  }
}
