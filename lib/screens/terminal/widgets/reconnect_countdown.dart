// 自动重连等待期间的倒计时展示逻辑。
//
// 抽取为不依赖 Flutter widget 的纯逻辑，仅使用 ValueNotifier/Timer，
// 便于编写单元测试（与 terminal_zoom.dart 同一策略）。不依赖 ssh_provider 的状态类型，
// 仅通过参数接收同步所需的数据。
// 所需的数据值。

import 'dart:async';

import 'package:flutter/foundation.dart';

/// 距离下次重试时间的剩余秒数（向上取整）。
///
/// 刚进入等待时若截止时间为 `now + 5s`，差值可能为 4.99s，若向下取整
/// （inSeconds）会从「4s」开始显示。作为倒计时应从「5s → 4s → …」递减，
/// 因此使用向上取整。
int remainingSecondsUntil(DateTime until, {DateTime? now}) {
  final ms = (now ?? DateTime.now()).difference(until).inMilliseconds.abs();
  if (ms <= 0) return 0;
  return (ms / 1000).ceil();
}

/// 管理自动重连等待倒计时（剩余秒数）的逻辑。
///
/// 等待期间没有 state 迁移，故通过 1 秒周期 Timer 仅更新 Notifier，
/// 只重建指示器子组件（不触发父级 build()）。等待结束、重连完成或
/// 停止时重置为 null（UI 恢复显示连接中的 Reconnecting 状态）。
class ReconnectCountdown {
  final ValueNotifier<int?> _notifier = ValueNotifier<int?>(null);
  Timer? _timer;
  bool _disposed = false;

  /// 剩余秒数（null = 隐藏）。
  ValueListenable<int?> get remaining => _notifier;

  /// 将重连等待倒计时与状态变化同步。
  ///
  /// 自动重连分为退避等待（[nextRetryAt] 在未来）与实际连接阶段
  /// （等待结束后）。等待期间以 1 秒周期向 Notifier 推送剩余秒数。
  void sync({
    required bool isReconnecting,
    required bool isWaitingForNetwork,
    DateTime? nextRetryAt,
  }) {
    if (_disposed) return;
    final waitingForRetry =
        isReconnecting &&
        !isWaitingForNetwork &&
        nextRetryAt != null &&
        nextRetryAt.isAfter(DateTime.now());

    if (!waitingForRetry) {
      _stopTimer();
      return;
    }

    // 采用以等待开始时的剩余秒为初值的递减计数器。若每次 tick 重新读取
    // DateTime.now()，定时器触发与系统时钟的偏差会导致数字跳变或停滞，因此
    // 跟随 Timer 的 1 秒周期递减。实际重试调度由 ssh_provider 的定时器管理，
    // 此处计数器仅用于展示已足够准确；状态变化（如设置新的 nextRetryAt）时会重新同步。
    // （接上句）。
    _timer?.cancel();
    _notifier.value = remainingSecondsUntil(nextRetryAt);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      final remaining = _notifier.value;
      if (remaining == null || remaining <= 1) {
        // 等待结束 → 切换回连接进行中的展示
        _stopTimer();
        return;
      }
      _notifier.value = remaining - 1;
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _notifier.value = null;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _notifier.dispose();
  }
}
