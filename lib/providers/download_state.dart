/// 定义下载传输的不可变状态模型（枚举 + 值对象 + 派生汇总）。
library;

/// 下载传输阶段。
enum DownloadPhase {
  /// 空闲中（未执行任何任务的状态）。
  idle,

  /// 正在选择保存目标、执行冲突预扫描。
  selecting,

  /// 串行下载队列执行中。
  downloading,

  /// 单文件下载正在等待 Save-As 导出（用户选择保存位置）。
  exporting,

  /// 同名冲突等待覆盖确认（由预扫描检出）。
  awaitingOverwrite,

  /// 已被用户取消中断，状态已确定。
  cancelled,

  /// 所有条目处理完成（含部分失败或跳过）。
  completed,

  /// 因 SSH 断连等原因进入确定的 error 状态。
  error,
}

/// 单个下载条目的状态。
class DownloadItemState {
  final String remotePath;

  /// 清理后的显示名（basename）。
  final String name;

  /// 总字节数。≤0 表示大小未知（基础契约：未知时显示不确定进度）。
  final int totalBytes;

  /// 已传输字节数（累计）。
  final int bytesReceived;

  /// 用于显示的设备端保存路径。
  ///
  /// - 单文件（[DownloadNotifier.startSingleTmpDownload]）：初始为 tmp 实际路径，Save-As 导出完成后
  /// 更新为返回的路径（例如 `Download/sample.txt`）。
  /// - 批量（[DownloadNotifier.startDownloads]）：仅清理后的 name（实际路径由
  /// [DownloadDestination] 管理）。
  final String localPath;

  /// 是否因传输错误（含写入 I/O 错误）失败。
  final bool isError;

  /// 是否在覆盖确认中决定「跳过」（从队列排除）。
  final bool isSkipped;

  /// 是否已正常完成（用于精确统计 completedCount 的扩展字段）。
  final bool isCompleted;

  /// 失败原因（单个条目的错误详情）。
  final String? errorMessage;

  /// 传给 `destination.open(name, overwrite:)` 的覆盖标志。
  ///
  /// 默认 `false`（新建文件，由保存目标实现编号）。决定覆盖或重命名编号时
  /// 为 `true`（抑制 SAF 侧自动编号，确保使用已确定的名称）。
  final bool overwrite;

  const DownloadItemState({
    required this.remotePath,
    required this.name,
    required this.localPath,
    this.totalBytes = 0,
    this.bytesReceived = 0,
    this.isError = false,
    this.isSkipped = false,
    this.isCompleted = false,
    this.errorMessage,
    this.overwrite = false,
  });

  DownloadItemState copyWith({
    String? name,
    String? localPath,
    int? totalBytes,
    int? bytesReceived,
    bool? isError,
    bool? isSkipped,
    bool? isCompleted,
    String? errorMessage,
    bool? overwrite,
  }) {
    return DownloadItemState(
      remotePath: remotePath,
      name: name ?? this.name,
      localPath: localPath ?? this.localPath,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesReceived: bytesReceived ?? this.bytesReceived,
      isError: isError ?? this.isError,
      isSkipped: isSkipped ?? this.isSkipped,
      isCompleted: isCompleted ?? this.isCompleted,
      errorMessage: errorMessage ?? this.errorMessage,
      overwrite: overwrite ?? this.overwrite,
    );
  }
}

/// 下载传输的整体状态。
class DownloadState {
  final DownloadPhase phase;
  final List<DownloadItemState> items;

  /// 整个批次（或断连、启动失败）的错误消息。
  final String? errorMessage;

  /// 同名冲突等待覆盖确认的条目（仅在 awaitingOverwrite 期间非空）。
  final List<DownloadItemState> collidingItems;

  /// 最近一次传输速度展示（已用 `formatTransferSpeed` 格式化好的字段）。
  /// 因 EMA 状态由 DownloadNotifier 持有，无法通过纯 getter 推导。
  final String speedLabel;

  const DownloadState({
    this.phase = DownloadPhase.idle,
    this.items = const [],
    this.errorMessage,
    this.collidingItems = const [],
    this.speedLabel = '',
  });

  /// 已传输字节数（全部条目累计）。
  int get receivedBytes => items.fold(0, (s, i) => s + i.bytesReceived);

  /// 总字节数（排除未知=0 的项，用于显示）。
  int get totalBytes =>
      items.fold(0, (s, i) => s + (i.totalBytes > 0 ? i.totalBytes : 0));

  /// 正常完成的条目数。
  int get completedCount =>
      items.where((i) => i.isCompleted && !i.isError).length;

  /// 失败的条目数。
  int get failedCount => items.where((i) => i.isError).length;

  /// 跳过的条目数。
  int get skippedCount => items.where((i) => i.isSkipped).length;

  /// 整体进度（0.0〜1.0）。按**已知大小的累计/总和**计算部分进度，
  /// 没有已知大小时为 null（不确定进度，遵循基础契约 totalBytes<=0 = 大小未知）。
  double? get fraction {
    var knownTotal = 0;
    var knownReceived = 0;
    for (final i in items) {
      if (i.totalBytes <= 0) continue;
      knownTotal += i.totalBytes;
      knownReceived += i.bytesReceived > i.totalBytes
          ? i.totalBytes
          : i.bytesReceived;
    }
    if (knownTotal <= 0) return null;
    return knownReceived / knownTotal;
  }

  DownloadState copyWith({
    DownloadPhase? phase,
    List<DownloadItemState>? items,
    String? errorMessage,
    bool clearError = false,
    List<DownloadItemState>? collidingItems,
    String? speedLabel,
  }) {
    return DownloadState(
      phase: phase ?? this.phase,
      items: items ?? this.items,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      collidingItems: collidingItems ?? this.collidingItems,
      speedLabel: speedLabel ?? this.speedLabel,
    );
  }
}
