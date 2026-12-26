/// 自适应轮询间隔计算
///
/// 根据连续无内容变化的轮询次数动态调整轮询间隔：
/// 高频更新时缩短间隔，空闲时拉长间隔。
class AdaptivePollingInterval {
  /// 最小轮询间隔（毫秒）
  static const int minInterval = 50;

  /// 最大轮询间隔（毫秒）：空闲时使用
  static const int maxInterval = 2000;

  /// 默认轮询间隔（毫秒）
  static const int defaultInterval = 100;

  /// 高频更新阈值（连续无变化帧数不超过此值时处于高频模式）
  static const int highFrequencyThreshold = 3;

  /// 低频更新阈值（连续无变化帧数达到此值时进入低频模式）
  static const int lowFrequencyThreshold = 15;

  /// 计算当前应使用的轮询间隔。
  ///
  /// [unchangedFrames] 连续未发生变化的轮询次数。
  static int calculateInterval(int unchangedFrames) {
    // 高頻度更新中（htop等）
    if (unchangedFrames <= highFrequencyThreshold) {
      return minInterval;
    }

    // 当前处于低频更新（空闲）状态
    if (unchangedFrames >= lowFrequencyThreshold) {
      return maxInterval;
    }

    // 中间状态：线性插值
    final ratio =
        (unchangedFrames - highFrequencyThreshold) /
        (lowFrequencyThreshold - highFrequencyThreshold);
    return (minInterval + (maxInterval - minInterval) * ratio).round();
  }
}
