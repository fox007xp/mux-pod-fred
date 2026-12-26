import 'dart:async';

import 'package:dartssh2/dartssh2.dart';

import '../../l10n/app_localizations.dart';
import 'ssh_models.dart';

/// Keep-alive 的唯一所有者。
///
/// 负责 Timer 调度、间隔动态调整、失败阈值判定，并持有 3 个计数器
/// （failure / success / currentInterval）。probe 执行（相当于 HEAD
/// `SshClient._sendKeepAlive` 的 execute 部分）与故障通知（onDead）
/// 都通过 facade 接线的闭包完成。
class SshKeepAlive {
  SshKeepAlive({
    required this.timerFactory,
    required this.probe,
    required this.onDead,
    required this.isConnected,
    required this.client,
    required this.l10n,
  });

  /// 注入 Timer 创建（测试用）。
  final Timer Function(Duration duration, void Function() callback)
  timerFactory;

  /// keep-alive probe 的执行路径（相当于 HEAD `_sendKeepAlive` 的 execute）。
  final Future<void> Function() probe;

  /// 统一处理达到失败阈值时的状态迁移与事件触发（接收消息）。
  /// 由 facade 接线到 state controller / event broker。
  final void Function(String message) onDead;

  /// 是否已连接（返回当前值的闭包）。用于判定 probe 是否继续。
  final bool Function() isConnected;

  /// SSH 传输本体（返回当前值的闭包）。
  final SSHClient? Function() client;

  /// 本地化字符串提供者（返回当前值的闭包）。
  final AppLocalizations? Function() l10n;

  /// Keep-alive 定时器
  Timer? _keepAliveTimer;
  bool _running = false;
  int _generation = 0;

  /// Keep-alive 最小间隔（秒）
  static const int _minKeepAliveIntervalSeconds = 5;

  /// Keep-alive 最大间隔（秒）
  static const int _maxKeepAliveIntervalSeconds = 30;

  /// Keep-alive timeout. 3s gives fast detection and holds on a LAN, but a
  /// cellular link, a VPN or a relayed hop misses a 3s round trip routinely,
  /// and the phone throttling timers in the background makes it likelier still.
  ///
  /// 供 probe 闭包（facade 接线）的 CommandRequest 超时使用。
  ///
  /// 🤝3：可按单连接或全局设置覆盖（[keepAliveProbeTimeoutSeconds]）。
  /// 该 static const 既是「自动」时的基准值，也是实例值的默认值。
  static const int keepAliveTimeoutSeconds = 10;

  /// 自动方式（`10 + hops × 5`）中每多一个 hop 加上的秒数。
  ///
  /// 源自 R7：经 jump 的往返每多一跳都会增加延迟与抖动，
  /// 与直连相同的 10 秒容易误判为断线（R7）。
  static const int keepAliveTimeoutPerHopSeconds = 5;

  /// Consecutive keep-alive failures before the connection is declared dead.
  /// A single lost probe is normal on a mobile link and must not tear down a
  /// live session; detection stays fast because the probe interval already
  /// shortens on failure.
  static const int _keepAliveFailureThreshold = 3;

  /// Consecutive keep-alive failures so far.
  int _keepAliveFailureCount = 0;

  /// 当前 Keep-alive 间隔（动态调整）
  int _currentKeepAliveIntervalSeconds = 10;

  /// Keep-alive連続成功回数
  int _keepAliveSuccessCount = 0;

  /// keepalive probe 的超时（秒、🤝3）。
  ///
  /// 由 facade 在连接时设置解析出的值（[resolveKeepAliveTimeoutSeconds]）。
  /// 未设置（默认）时仍用 [keepAliveTimeoutSeconds]（10 秒），
  /// 直连与未设置的默认行为不变。probe 闭包引用该当前值。
  int keepAliveProbeTimeoutSeconds = keepAliveTimeoutSeconds;

  /// 解析 keepalive probe 超时（秒）的纯函数（🤝3）。
  ///
  /// 优先级：perConnection（单连接） > global（全局设置） > 自动。
  /// 自动方式：有 proxy = [keepAliveTimeoutSeconds] +
  /// hops × [keepAliveTimeoutPerHopSeconds]；无 = [keepAliveTimeoutSeconds]。
  ///
  /// 放置理由（OQ-3）：为避免依赖方向变成 models → keep_alive，
  /// 放在 ssh_keep_alive 一侧；因为要用 [SshProxyOptions] 类型而 import
  /// ssh_models（models 不 import keep_alive）。
  static int resolveKeepAliveTimeoutSeconds({
    int? perConnection,
    int? global,
    SshProxyOptions? proxy,
  }) {
    if (perConnection != null) return perConnection;
    if (global != null) return global;
    return keepAliveTimeoutSeconds +
        (proxy?.hops.length ?? 0) * keepAliveTimeoutPerHopSeconds;
  }

  /// 启动 Keep-alive（相当于 HEAD 的 `SshClient._startKeepAlive`）。
  void start() {
    stop();
    _running = true;
    _currentKeepAliveIntervalSeconds = 10; // 初期値10秒
    _keepAliveSuccessCount = 0;
    _keepAliveFailureCount = 0;
    // inventory: SSH-LIFE-009
    _scheduleNextKeepAlive();
  }

  /// 调度下一次 Keep-alive
  void _scheduleNextKeepAlive() {
    if (!_running) return;
    final generation = _generation;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = timerFactory(
      Duration(seconds: _currentKeepAliveIntervalSeconds),
      () async {
        // inventory: SSH-LIFE-012
        if (!_running || generation != _generation) return;
        await _sendKeepAlive(generation);
        if (_running && generation == _generation && isConnected()) {
          _scheduleNextKeepAlive();
        }
      },
    );
  }

  /// 停止 Keep-alive
  void stop() {
    _running = false;
    _generation++;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
  }

  // inventory: SSH-LIFE-011
  /// 调整 Keep-alive 间隔
  void _adjustKeepAliveInterval({required bool success}) {
    if (success) {
      _keepAliveSuccessCount++;
      // 连续成功 3 次则延长间隔
      if (_keepAliveSuccessCount >= 3) {
        _currentKeepAliveIntervalSeconds =
            (_currentKeepAliveIntervalSeconds + 5).clamp(
              _minKeepAliveIntervalSeconds,
              _maxKeepAliveIntervalSeconds,
            );
        _keepAliveSuccessCount = 0;
      }
    } else {
      // 失败时恢复为最小间隔
      _currentKeepAliveIntervalSeconds = _minKeepAliveIntervalSeconds;
      _keepAliveSuccessCount = 0;
    }
  }

  /// 发送 Keep-alive 包（相当于 HEAD 的 `SshClient._sendKeepAlive`）。
  Future<void> _sendKeepAlive(int generation) async {
    if (!isConnected() || client() == null) {
      return;
    }

    try {
      // 经持久 shell 做 keep-alive（更快）
      // inventory: SSH-033
      // inventory: LEGACY-0159
      await probe();
      if (!_running || generation != _generation) return;
      _keepAliveFailureCount = 0;
      _adjustKeepAliveInterval(success: true);
    } catch (e) {
      if (!_running || generation != _generation) return;
      _adjustKeepAliveInterval(success: false);
      _keepAliveFailureCount++;
      if (_keepAliveFailureCount < _keepAliveFailureThreshold) {
        // Probe more often (the interval already shortened) and give the link
        // a chance to come back before tearing the session down.
        return;
      }
      final message =
          l10n()?.sshConnectionLostDetail(e.toString()) ??
          'Connection lost: $e';
      onDead(message);
    }
  }
}
