import '../services/sftp/transfer_format.dart';
import '../services/sftp/transfer_progress.dart';

/// 进度采样（节流判断结果）。
class ProgressSample {
  const ProgressSample({
    required this.shouldPublish,
    required this.cumulative,
    required this.speedLabel,
  });

  /// 是否应同步到 state（是否通过了 100ms 节流）。
  final bool shouldPublish;

  /// 全部条目的累计接收字节数。
  final int cumulative;

  /// 最近一次传输速度文本（已调用 `formatTransferSpeed`），非发布时为空字符串。
  final String speedLabel;
}

/// 计算进度的内部累加、100ms 节流判断、EMA 速度与速度标签。
///
/// 不直接更新 state（DownloadState），只把通过节流的采样
/// 将 [ProgressSample.shouldPublish] 置为 true 后报告给调用方（shell）。
/// 在条目边界通过 [reset] 重置测速区间（防止拉低整体速度显示）。
class DownloadProgressTracker {
  DownloadProgressTracker({
    this.progressThrottle = const Duration(milliseconds: 100),
    DateTime Function()? clock,
  }) : _ema = TransferSpeedEma(clock: clock);

  /// 进度同步到 state 的最小间隔，100ms 节流由传输任务层负责。
  final Duration progressThrottle;

  final TransferSpeedEma _ema;
  DateTime? _lastProgressAt;

  /// 上报累计接收字节 [doneBytes]，并计算节流判断、EMA 速度与速度标签。
  ///
  /// [totalBytes] 为条目总字节数（≤0 表示大小未知）。不参与节流判断和速度
  /// 计算（大小由持有方 [DownloadBatchSession.items] 更新），但为保证
  /// 进度采样完整仍接收它。首次采样（节流通过）速度记为 0。
  ProgressSample update(int doneBytes, int totalBytes, DateTime now) {
    final shouldPublish =
        _lastProgressAt == null ||
        now.difference(_lastProgressAt!) >= progressThrottle;
    if (!shouldPublish) {
      return ProgressSample(
        shouldPublish: false,
        cumulative: doneBytes,
        speedLabel: '',
      );
    }
    _lastProgressAt = now;
    final speed = _ema.update(doneBytes, now: now);
    final speedLabel = formatTransferSpeed(speed);
    return ProgressSample(
      shouldPublish: true,
      cumulative: doneBytes,
      speedLabel: speedLabel,
    );
  }

  /// 重置测速状态（条目边界或批次开始时）。
  void reset() {
    _ema.reset();
    _lastProgressAt = null;
  }
}
