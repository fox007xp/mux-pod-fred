import 'dart:async';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_lookup.dart';
import '../../services/network/network_monitor.dart';
import 'ssh_state.dart';

/// 重连策略（协作对象）
///
/// 仅由 `ssh_provider.dart`（[SshNotifier]）创建并持有。
/// 负责「何时以及等待多久后重试」：指数退避（1s 起、×1.5、
/// 最大延迟上限、无限重试）、Timer 调度、single-flight
/// （在 [SshConnectionOrchestrator.reconnectConnection] 侧）、网络
/// pause/resume（离线暂停、恢复即继续）、reconnectNow /
/// reset。实际的重连执行委托给注入的 `reconnectAction`。
class SshReconnectPolicy {
  // 无限重试模式（0 表示无上限）
  static const int _maxReconnectAttempts = 0; // 无上限

  // 指数退避（最大 30 秒）
  static const int _baseDelayMs = 1000;
  static const int _maxDelayMs = 30000;
  static const double _backoffMultiplier = 1.5;

  final Future<bool> Function() _reconnectAction;
  final bool Function() _hasLastConnection;
  final SshState Function() _getState;
  final void Function(SshState Function(SshState)) _updateState;

  // 用于网络状态监听
  StreamSubscription<NetworkStatus>? _networkStatusSubscription;
  StreamSubscription<void>? _networkChangeSubscription;

  // 重连定时器
  Timer? _reconnectTimer;
  Completer<bool>? _pending;
  bool _enabled = true;

  void setEnabled(bool enabled) {
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (!enabled) {
      cancelTimer();
      _updateState((s) => s.copyWith(isReconnecting: false, isPaused: false));
    }
  }

  SshReconnectPolicy({
    required Future<bool> Function() reconnectAction,
    required bool Function() hasLastConnection,
    required SshState Function() getState,
    required void Function(SshState Function(SshState)) updateState,
  }) : _reconnectAction = reconnectAction,
       _hasLastConnection = hasLastConnection,
       _getState = getState,
       _updateState = updateState;

  /// 按设置语言解析的本地化字符串。
  AppLocalizations get _l10n => lookupL10n();

  /// 是否允许安排下一次重连（无限重试或尚未达到上限）
  bool get shouldScheduleNextAttempt =>
      _enabled &&
      (_maxReconnectAttempts == 0 ||
          _getState().reconnectAttempt < _maxReconnectAttempts);

  /// 开始监听网络状态
  void startNetworkMonitoring(
    Stream<NetworkStatus> stream, {
    Stream<void>? anyChange,
  }) {
    _networkStatusSubscription = stream.listen(_onNetworkStatusChanged);
    _networkChangeSubscription = anyChange?.listen(
      (_) => _onAnyNetworkChange(),
    );
  }

  /// 任何网络变化（Wi-Fi↔移动、VPN 断开/重连等）的处理。
  ///
  /// 这类变化不会改变在线状态，但路径可能已恢复：重连中则重置退避并立即重试。
  void _onAnyNetworkChange() {
    final s = _getState();
    if (!_enabled || !s.isReconnecting || !s.isNetworkAvailable) return;
    _updateState((s) => s.copyWith(isPaused: false, reconnectAttempt: 0));
    cancelTimer();
    _reconnectAction();
  }

  /// 应用回到前台时调用：已断开或正在等退避则立即重连。
  ///
  /// 正在建立连接（初始/手动连接）时不介入。
  void onAppResumed() {
    final s = _getState();
    if (!_enabled ||
        !_hasLastConnection() ||
        s.isConnected ||
        s.isConnecting ||
        !s.isNetworkAvailable) {
      return;
    }
    cancelTimer();
    _updateState(
      (s) => s.copyWith(
        isReconnecting: true,
        isPaused: false,
        reconnectAttempt: 0,
      ),
    );
    _reconnectAction();
  }

  /// 网络状态变化处理函数
  void _onNetworkStatusChanged(NetworkStatus status) {
    final isOnline = status == NetworkStatus.online;

    _updateState((s) => s.copyWith(isNetworkAvailable: isOnline));

    if (isOnline) {
      // 从离线恢复为在线时
      if (_enabled && _getState().isPaused && _getState().isReconnecting) {
        // 立即尝试重连（无延迟）
        _updateState((s) => s.copyWith(isPaused: false, reconnectAttempt: 0));
        cancelTimer();
        // 直接触发重连动作立即重连
        _reconnectAction();
      }
    } else {
      // 变为离线时
      if (_getState().isReconnecting) {
        // 暂停重连
        _updateState((s) => s.copyWith(isPaused: true));
        cancelTimer();
      }
    }
  }

  /// 计算重连延迟（指数退避）
  int _calculateDelay(int attempt) {
    final delay = (_baseDelayMs * _pow(_backoffMultiplier, attempt)).round();
    return delay.clamp(_baseDelayMs, _maxDelayMs);
  }

  /// 幂运算
  double _pow(double base, int exponent) {
    double result = 1.0;
    for (int i = 0; i < exponent; i++) {
      result *= base;
    }
    return result;
  }

  /// 尝试重连
  ///
  /// 供自动重连使用，按指数退避无限重试。
  /// 网络离线时暂停，网络恢复时自动继续。
  Future<bool> reconnect() async {
    if (!_enabled || !_hasLastConnection()) {
      return false;
    }

    // 网络离线时暂停
    if (!_getState().isNetworkAvailable) {
      _updateState(
        (s) => s.copyWith(
          isReconnecting: true,
          isPaused: true,
          error: _l10n.termWaitingForNetwork,
        ),
      );
      return false;
    }

    final attempt = _getState().reconnectAttempt;

    // 仅在非无限重试时检查上限
    if (_maxReconnectAttempts > 0 && attempt >= _maxReconnectAttempts) {
      _updateState(
        (s) => s.copyWith(
          isReconnecting: false,
          error: _l10n.sshMaxReconnectAttemptsReached,
        ),
      );
      return false;
    }

    final delayMs = _calculateDelay(attempt);
    final nextRetry = DateTime.now().add(Duration(milliseconds: delayMs));

    _updateState(
      (s) => s.copyWith(
        isReconnecting: true,
        isPaused: false,
        reconnectAttempt: attempt + 1,
        reconnectDelayMs: delayMs,
        nextRetryAt: nextRetry,
      ),
    );

    // 延迟后执行重连
    cancelTimer();
    final completer = Completer<bool>();
    _pending = completer;
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () async {
      if (!_enabled) {
        cancelTimer();
        return;
      }
      final result = await _reconnectAction();
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    });

    return completer.future;
  }

  /// 立即尝试重连（供用户主动操作使用）
  ///
  /// 省电开关（[_enabled]）与自动重连一样生效（省电停止期间
  /// 手动重连也不发起，遵循现有契约）。为让 UI 感知正在尝试重连，
  /// 先置位重连中标志再执行尝试。
  Future<bool> reconnectNow() async {
    if (!_enabled) return false;
    cancelTimer();
    _updateState(
      (s) => s.copyWith(
        isReconnecting: true,
        reconnectAttempt: 0,
        isPaused: false,
      ),
    );
    return _reconnectAction();
  }

  /// 重置重连状态
  void reset() {
    cancelTimer();
    _updateState(
      (s) => s.copyWith(
        isReconnecting: false,
        isPaused: false,
        reconnectAttempt: 0,
        reconnectDelayMs: null,
        nextRetryAt: null,
      ),
    );
  }

  /// 仅取消重连定时器（供 disconnect 使用）
  void cancelTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete(false);
  }

  /// onDispose 清理（定时器与网络监听）
  void stop() {
    cancelTimer();
    _networkStatusSubscription?.cancel();
    _networkChangeSubscription?.cancel();
  }
}
