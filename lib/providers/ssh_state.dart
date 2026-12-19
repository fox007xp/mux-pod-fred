import '../../services/ssh/ssh_connection_state.dart';

/// SSH接続状態
class SshState {
  final SshConnectionState connectionState;
  final String? error;

  /// 当前错误是否为认证失败（密码或密钥被拒）。
  ///
  /// 和 [error] 一样随每次 copyWith 重新写入：没有传入就清掉。
  final bool isAuthFailure;

  /// 当前错误是否来自跳板机（连接、认证、转发失败等）。写入规则同 [isAuthFailure]。
  final bool isProxyFailure;

  /// 当前连接的前台服务因通知权限未授予而没有启动。
  ///
  /// 只在后台模式不是"优先省电"时置位。和 [isAuthFailure] 不同，这个标志跨
  /// copyWith 保留：新的连接开始或断开时才清掉，所以终端页看它的 false→true
  /// 变化就能做到一条连接只提示一次。
  final bool isNotificationPermissionDenied;

  final String? sessionTitle;
  final bool isReconnecting;
  final int reconnectAttempt;
  final int? reconnectDelayMs;

  /// ネットワークが利用可能か
  final bool isNetworkAvailable;

  /// 次回リトライ予定時刻
  final DateTime? nextRetryAt;

  /// 再接続が一時停止中か（ネットワーク不可時）
  final bool isPaused;

  const SshState({
    this.connectionState = SshConnectionState.disconnected,
    this.error,
    this.isAuthFailure = false,
    this.isProxyFailure = false,
    this.isNotificationPermissionDenied = false,
    this.sessionTitle,
    this.isReconnecting = false,
    this.reconnectAttempt = 0,
    this.reconnectDelayMs,
    this.isNetworkAvailable = true,
    this.nextRetryAt,
    this.isPaused = false,
  });

  SshState copyWith({
    SshConnectionState? connectionState,
    String? error,
    bool? isAuthFailure,
    bool? isProxyFailure,
    bool? isNotificationPermissionDenied,
    String? sessionTitle,
    bool? isReconnecting,
    int? reconnectAttempt,
    int? reconnectDelayMs,
    bool? isNetworkAvailable,
    DateTime? nextRetryAt,
    bool? isPaused,
  }) {
    return SshState(
      connectionState: connectionState ?? this.connectionState,
      error: error,
      isAuthFailure: isAuthFailure ?? false,
      isProxyFailure: isProxyFailure ?? false,
      isNotificationPermissionDenied:
          isNotificationPermissionDenied ?? this.isNotificationPermissionDenied,
      sessionTitle: sessionTitle ?? this.sessionTitle,
      isReconnecting: isReconnecting ?? this.isReconnecting,
      reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
      reconnectDelayMs: reconnectDelayMs,
      isNetworkAvailable: isNetworkAvailable ?? this.isNetworkAvailable,
      nextRetryAt: nextRetryAt,
      isPaused: isPaused ?? this.isPaused,
    );
  }

  bool get isConnected => connectionState == SshConnectionState.connected;
  bool get isConnecting => connectionState == SshConnectionState.connecting;
  bool get isDisconnected => connectionState == SshConnectionState.disconnected;
  bool get hasError => connectionState == SshConnectionState.error;

  /// オフラインで待機中か
  bool get isWaitingForNetwork => isPaused && !isNetworkAvailable;
}
