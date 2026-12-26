/// 窗格读取的通用 domain 模型（基于读取意图）。
///
/// 旧的 `PaneContentReader.readPane` 通过 `historyLines` 的正负与大小
/// （`-120` = 实时 / `-100000` = 深度历史）推断调用目的。
/// 这暴露了源自 tmux `capture-pane -S` 的负数约定，与 herdr 的
/// `pane read --lines N`（只接受正数）不对称。因此把读取「目的」与
/// 「行数」拆分为 [PaneReadPurpose] 与 [PaneReadRequest] 显式表达
/// （根本修复 bug 4，废弃魔法数 `-120/-100000/-32768` 的含义推断）。
library;

/// 窗格读取的目的。
enum PaneReadPurpose {
  /// 实时轮询（只取最近尾部若干行，渲染热路径）。
  live,

  /// 完整滚动回退缓冲（深历史，用于滚动模式或过度滚动）。
  scrollback,
}

/// 窗格读取请求（与后端无关）。
///
/// [maxLines] 是「最多获取这么多行」的上限，各后端的具体解释
/// 由 reader 实现（通过 `PaneHistoryPolicy`）决定：
/// - tmux：`capture-pane -S -maxLines`（受服务端 history-limit 限制）
/// - herdr：`pane read --lines maxLines`（直接把请求行数作为上限）
class PaneReadRequest {
  /// 目标窗格的 pane ID。
  final String paneId;

  /// 读取目的（实时 / 滚动回退）。
  final PaneReadPurpose purpose;

  /// 最多获取的行数（正整数）。
  final int maxLines;

  const PaneReadRequest({
    required this.paneId,
    required this.purpose,
    required this.maxLines,
  });

  /// 构造实时轮询请求。
  ///
  /// [maxLines] 为实时窗口行数（默认 [PaneHistoryPolicy.liveTailLines]）。
  const PaneReadRequest.live({
    required this.paneId,
    this.purpose = PaneReadPurpose.live,
    this.maxLines = 120,
  });

  /// 构造完整滚动回退请求。
  ///
  /// [maxLines] 为滚动回退上限（默认由 policy 决定）。
  const PaneReadRequest.scrollback({
    required this.paneId,
    this.purpose = PaneReadPurpose.scrollback,
    this.maxLines = 100000,
  });

  @override
  String toString() => 'PaneReadRequest($paneId, $purpose, maxLines=$maxLines)';
}
