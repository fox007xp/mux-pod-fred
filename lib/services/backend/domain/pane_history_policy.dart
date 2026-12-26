/// 窗格历史回溯获取策略（按后端区分）。
///
/// 原先由 `TerminalScreen` 按后端类型分支（`_deepHistoryLineCount()`）决定
/// 计算行数。实时窗口行数、回溯上限和获取策略现由
/// 各 backend 含义不同因此抽为独立策略（针对 Bug 4 的根因修复）。
library;

import 'multiplexer_backend.dart';

/// 历史回溯获取策略（决定使用哪种传输通道）。
enum HistoryRetrievalStrategy {
  /// 与实时轮询相同的持久 shell（复用通道、低延迟）。
  persistent,

  /// 通过临时通道（exec）获取大批量输出。
  ephemeral,
}

/// 窗格历史回溯获取策略。
///
/// [liveTailLines]：实时轮询获取的最近行数。
/// [scrollbackLimit]：滚动回溯获取的最大行数。
/// [scrollbackStrategy]：滚动回溯获取的传输策略。
class PaneHistoryPolicy {
  /// 实时轮询默认读取行数。
  static const int defaultLiveTailLines = 120;

  /// 滚动回溯默认行数上限。
  static const int defaultScrollbackLimit = 100000;

  /// 滚动回溯行数上限的最小值（用于钳制用户设置）。
  static const int minScrollbackLimit = 200;

  /// 滚动回溯行数上限的最大值（用于钳制用户设置）。
  static const int maxScrollbackLimit = 20000;

  final int liveTailLines;
  final int scrollbackLimit;
  final HistoryRetrievalStrategy scrollbackStrategy;

  const PaneHistoryPolicy({
    this.liveTailLines = defaultLiveTailLines,
    this.scrollbackLimit = defaultScrollbackLimit,
    this.scrollbackStrategy = HistoryRetrievalStrategy.ephemeral,
  });
}

/// 根据 backend 类型解析 [PaneHistoryPolicy]。
///
/// - tmux：实时走 persistent，滚动回溯走 exec（capturePane）。
///   由服务器侧 history-limit（setHistoryLimit = scrollbackLines）限制
///   因此滚动回溯发送较大的请求行数并交由服务器处理。
/// - herdr：服务端没有历史上限设置，因此请求行数 = scrollbackLines
///   （钳制在 [PaneHistoryPolicy.minScrollbackLimit]..[maxScrollbackLimit] 内）。
///   滚动回溯也统一走 persistent（`pane read --lines N` 单一通道）。
class PaneHistoryPolicyResolver {
  /// 根据 [configuredScrollbackLines]（用户设置的 scrollbackLines），
  /// 返回与 [backend] 对应的策略。
  static PaneHistoryPolicy forBackend(
    MultiplexerBackendKind backend, {
    int configuredScrollbackLines = 10000,
  }) {
    return switch (backend) {
      MultiplexerBackendKind.tmux => PaneHistoryPolicy(
        scrollbackStrategy: HistoryRetrievalStrategy.ephemeral,
      ),
      MultiplexerBackendKind.herdr => PaneHistoryPolicy(
        scrollbackLimit: configuredScrollbackLines.clamp(
          PaneHistoryPolicy.minScrollbackLimit,
          PaneHistoryPolicy.maxScrollbackLimit,
        ),
        scrollbackStrategy: HistoryRetrievalStrategy.persistent,
      ),
      MultiplexerBackendKind.unknown => const PaneHistoryPolicy(),
    };
  }
}
