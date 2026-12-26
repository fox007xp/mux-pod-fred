import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart' show AppLocalizations;
import '../l10n/l10n_lookup.dart';
import '../services/keychain/secure_storage.dart';
import '../services/ssh/ssh_client.dart';
import '../services/ssh/ssh_proxy_options_resolver.dart';
import '../services/tmux/tmux_facade.dart';
import '../services/tmux/tmux_contract.dart';
import '../services/tmux/tmux_models.dart';

import 'connection_provider.dart';
import 'settings_provider.dart';

// inventory: NOTIF-001
/// 基于 tmux 窗口标志的通知窗格信息
class AlertPane {
  // inventory: NOTIF-002
  // inventory: LEGACY-0104
  final String connectionId;
  // inventory: NOTIF-003
  // inventory: LEGACY-0105
  final String connectionName;
  // inventory: NOTIF-004
  // inventory: LEGACY-0106
  final String host;
  // inventory: NOTIF-005
  // inventory: LEGACY-0107
  final String sessionName;
  // inventory: NOTIF-005b
  /// tmux 会话 ID（例如 `"$0"`）。
  ///
  /// 为 null 时改用 sessionName 作为键（兼容旧数据）。
  final String? sessionId;
  // inventory: NOTIF-006
  // inventory: LEGACY-0108
  final int windowIndex;
  // inventory: NOTIF-007
  // inventory: LEGACY-0109
  final String windowName;
  // inventory: NOTIF-008
  // inventory: LEGACY-0110
  final Set<TmuxWindowFlag> flags;
  // inventory: NOTIF-009
  // inventory: LEGACY-0111
  final String paneId;
  // inventory: NOTIF-010
  // inventory: LEGACY-0112
  final int paneIndex;
  // inventory: NOTIF-011
  // inventory: LEGACY-0113
  final String? currentCommand;

  const AlertPane({
    required this.connectionId,
    required this.connectionName,
    required this.host,
    required this.sessionName,
    this.sessionId,
    required this.windowIndex,
    required this.windowName,
    required this.flags,
    required this.paneId,
    required this.paneIndex,
    this.currentCommand,
  });

  // inventory: NOTIF-012
  // inventory: LEGACY-0114
  String get key => '$connectionId:$sessionName:$windowIndex:$paneId';

  // inventory: NOTIF-013
  // inventory: LEGACY-0115
  /// 窗口级键（同一窗口的所有窗格共用）
  String get windowKey => '$connectionId:$sessionName:$windowIndex';

  // inventory: NOTIF-014
  /// 获取优先级最高的标志（bell > activity > silence）
  TmuxWindowFlag? get primaryFlag {
    if (flags.contains(TmuxWindowFlag.bell)) return TmuxWindowFlag.bell;
    if (flags.contains(TmuxWindowFlag.activity)) return TmuxWindowFlag.activity;
    if (flags.contains(TmuxWindowFlag.silence)) return TmuxWindowFlag.silence;
    return null;
  }
}

// inventory: NOTIF-015
/// 通知窗格列表的状态
class AlertPanesState {
  // inventory: NOTIF-016
  // inventory: LEGACY-0116
  final List<AlertPane> alertPanes;
  // inventory: NOTIF-017
  // inventory: LEGACY-0117
  final bool isLoading;
  // inventory: NOTIF-018
  // inventory: LEGACY-0118
  final String? error;

  const AlertPanesState({
    this.alertPanes = const [],
    this.isLoading = false,
    this.error,
  });

  // inventory: NOTIF-019
  // inventory: LEGACY-0119
  AlertPanesState copyWith({
    List<AlertPane>? alertPanes,
    bool? isLoading,
    String? error,
  }) {
    return AlertPanesState(
      alertPanes: alertPanes ?? this.alertPanes,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

// inventory: NOTIF-020
/// 管理通知窗格列表的 Notifier
class AlertPanesNotifier extends Notifier<AlertPanesState> {
  AlertPanesNotifier({SshClient? sshClient, TmuxContract? tmuxContract})
    : _injectedSshClient = sshClient,
      _tmuxContract = tmuxContract ?? tmuxFacade;

  final SshClient? _injectedSshClient;
  final TmuxContract _tmuxContract;

  // inventory: NOTIF-021
  static const _alertFlags = {
    TmuxWindowFlag.activity,
    TmuxWindowFlag.bell,
    TmuxWindowFlag.silence,
  };

  @override
  // inventory: NOTIF-022
  // inventory: LEGACY-0120
  AlertPanesState build() {
    return const AlertPanesState();
  }

  // inventory: NOTIF-023
  // inventory: LEGACY-0121
  /// 从本地列表移除提醒
  void dismiss(String key) {
    final updated = state.alertPanes.where((a) => a.key != key).toList();
    state = state.copyWith(alertPanes: updated);
  }

  // inventory: NOTIF-024
  // inventory: LEGACY-0122
  /// 清除 tmux 侧的窗口标志（通过 select-window 选中该窗口后再切回原窗口）
  Future<void> clearWindowFlag(AlertPane alert) async {
    final connectionsState = ref.read(connectionsProvider);
    final connection = connectionsState.connections
        .where((c) => c.id == alert.connectionId)
        .firstOrNull;
    if (connection == null) return;

    final storage = SecureStorageService();
    // inventory: LEGACY-0123
    try {
      final options = await _buildConnectOptions(
        connection,
        storage,
        lookupL10n(),
      );

      final sshClient = _injectedSshClient ?? SshClient();
      try {
        await sshClient.connect(
          host: connection.host,
          port: connection.port,
          username: connection.username,
          options: options,
          l10n: lookupL10n(),
        );

        // 选中该窗口以清除标志，再切回原窗口
        await _tmuxContract.selectWindow(
          sshClient.tmuxExecutor,
          alert.sessionName,
          alert.windowIndex,
        );
      } finally {
        await sshClient.disconnect();
      }
    } catch (e) {
      debugPrint('Failed to clear window flag: $e');
    }
  }

  /// 构建单个连接的连接选项（路径 ③）。
  ///
  /// 跳板机通过 [SshProxyOptionsResolver] 解析。解析失败
  /// （缺少密码、密钥不可用）会抛出 [SshProxyConnectionError]，因此
  /// **调用方必须在每个连接的 try 块内调用它，即使失败也要继续扫描其余连接（H2）**。
  /// 即使失败也要继续扫描其余连接（H2）**。
  /// keepalive 按「连接单独设置 > 全局设置」的优先级决定（🤝3）。
  Future<SshConnectOptions> _buildConnectOptions(
    Connection connection,
    SecureStorageService storage,
    AppLocalizations l10n,
  ) async {
    final proxyOptions = await const SshProxyOptionsResolver().resolve(
      connection.proxy,
      connectionId: connection.id,
      targetHost: connection.host,
      targetPort: connection.port,
      l10n: l10n,
    );
    final keepAliveTimeoutSeconds =
        connection.keepAliveTimeoutSeconds ??
        ref.read(settingsProvider).keepAliveTimeoutSeconds;
    if (connection.authMethod == 'key' && connection.keyId != null) {
      final privateKey = await storage.getPrivateKey(connection.keyId!);
      final passphrase = await storage.getPassphrase(connection.keyId!);
      return SshConnectOptions(
        privateKey: privateKey,
        passphrase: passphrase,
        multiplexer: connection.multiplexer,
        proxy: proxyOptions,
        keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
      );
    }
    final password = await storage.getPassword(connection.id);
    return SshConnectOptions(
      password: password,
      multiplexer: connection.multiplexer,
      proxy: proxyOptions,
      keepAliveTimeoutSeconds: keepAliveTimeoutSeconds,
    );
  }

  // inventory: NOTIF-025
  // inventory: LEGACY-0124
  /// 从所有连接获取提醒窗格
  Future<void> refresh() async {
    state = state.copyWith(isLoading: true, error: null);

    final connectionsState = ref.read(connectionsProvider);
    final connections = connectionsState.connections;
    final storage = SecureStorageService();
    final allAlertPanes = <AlertPane>[];

    for (final connection in connections) {
      // H2：构造 options（含 resolver）也在每个连接的 try 块内执行。
      // 避免某个连接的配置缺失（如跳板机密码缺失）导致整个扫描中断。
      final sshClient = _injectedSshClient ?? SshClient();
      try {
        final options = await _buildConnectOptions(
          connection,
          storage,
          lookupL10n(),
        );

        await sshClient.connect(
          host: connection.host,
          port: connection.port,
          username: connection.username,
          options: options,
          l10n: lookupL10n(),
        );

        final sessions = await _tmuxContract.listAllPanes(
          sshClient.tmuxExecutor,
        );

        for (final session in sessions) {
          for (final window in session.windows) {
            final windowAlertFlags = window.flags.intersection(_alertFlags);
            if (windowAlertFlags.isNotEmpty) {
              for (final pane in window.panes) {
                allAlertPanes.add(
                  AlertPane(
                    connectionId: connection.id,
                    connectionName: connection.name,
                    host: connection.host,
                    sessionName: session.name,
                    sessionId: session.id,
                    windowIndex: window.index,
                    windowName: window.name,
                    flags: windowAlertFlags,
                    paneId: pane.id,
                    paneIndex: pane.index,
                    currentCommand: pane.currentCommand,
                  ),
                );
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Failed to fetch alert panes for ${connection.name}: $e');
      } finally {
        await sshClient.disconnect();
      }
    }

    state = AlertPanesState(alertPanes: allAlertPanes);
  }
}

// inventory: NOTIF-026
/// 通知窗格 provider
final alertPanesProvider =
    NotifierProvider<AlertPanesNotifier, AlertPanesState>(() {
      return AlertPanesNotifier();
    });
