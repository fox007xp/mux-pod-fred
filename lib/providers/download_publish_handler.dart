import 'dart:async';

import '../l10n/app_localizations.dart';
import 'download_batch_session.dart';
import 'download_notification_sink.dart';
import 'download_progress_tracker.dart';
import 'download_state.dart';

/// 把队列事件（进度、完成、错误、断开、items publish）反映到 [DownloadState] 并
/// 发出通知的辅助类（shell 的 state 反映部分，按设计书风险 5 额外拆出）。
///
/// shell（[DownloadNotifier]）用函数注入 state 的读写和 l10n 解析，本类只
/// 负责「事件 → 反映 state + 通知」这一 publish 流程。不变式（HIGH#1 的世代
/// 守卫、M3 的 publish 抑制、取消×断开的 phase 守卫）与原 shell 实现
/// 保持同样的判定。
class DownloadPublishHandler {
  DownloadPublishHandler({
    required this.session,
    required this.progressTracker,
    required this.notificationSink,
    required this.clock,
    required this.l10n,
    required this.readState,
    required this.publishState,
  });

  /// 批次世代、令牌、条目、已占用名称、保存目标的所有者。
  final DownloadBatchSession session;

  /// 进度节流判定、EMA 速度、速度标签。
  final DownloadProgressTracker progressTracker;

  /// 组装并发出通知文本（fire-and-forget）。
  final DownloadNotificationSink notificationSink;

  /// 用于速度计算与节流判定的 clock。
  final DateTime Function() clock;

  /// 按设置语言解析出的本地化字符串。
  final AppLocalizations Function() l10n;

  /// 读取当前 [DownloadState]（用于 phase 守卫和派生值）。
  final DownloadState Function() readState;

  /// 写入 [DownloadState]（shell 的 state 赋值）。
  final void Function(DownloadState state) publishState;

  /// 把 session 的 items publish 反映到 [DownloadState.items]。
  void publishItems(List<DownloadItemState> items) {
    publishState(readState().copyWith(items: items));
  }

  /// 进度回调（每个 chunk）。内部累积（session.items）每个 chunk 都更新以
  /// 保证完成时的准确性，**写入 state 则按 100ms 节流**（基础 R12）。
  void onProgress(int batch, int index, int doneBytes, int totalBytes) {
    if (!session.updateItem(
      index,
      (prev) => prev.copyWith(
        bytesReceived: doneBytes,
        totalBytes: totalBytes > 0 ? totalBytes : prev.totalBytes,
      ),
      publish: false,
      batch: batch,
    )) {
      return; // 忽略旧批次（reset 后）的进度（HIGH#1）。
    }
    final now = clock();
    final cumulative = session.items.fold<int>(
      0,
      (s, i) => s + i.bytesReceived,
    );
    final sample = progressTracker.update(cumulative, totalBytes, now);
    if (!sample.shouldPublish) return;
    publishState(
      readState().copyWith(items: session.items, speedLabel: sample.speedLabel),
    );
    // 进度通知（与 100ms 节流 publish 同步，n/total、%、bytes、速度）。
    final st = readState();
    final fraction = st.fraction;
    final percent = fraction == null ? 0 : (fraction * 100).round();
    unawaited(
      notificationSink.progress(
        l10n: l10n(),
        index: index,
        count: session.items.length,
        percent: percent,
        receivedBytes: st.receivedBytes,
        speedLabel: sample.speedLabel,
      ),
    );
  }

  /// 条目边界: 重置速度区间（防止整体速度显示偏低）。
  void onItemBoundary() {
    progressTracker.reset();
  }

  /// 完成 publish（仅批量批次，M3）。
  void onBatchCompleted() {
    final hasErrors = session.items.any((i) => i.isError);
    final st = readState();
    publishState(
      DownloadState(
        phase: DownloadPhase.completed,
        items: session.items,
        errorMessage: hasErrors ? l10n().fileDownloadError : null,
        speedLabel: st.speedLabel,
      ),
    );
    // 把完成汇总（成功 a / 失败 b / 跳过 c）写进通知。
    unawaited(
      notificationSink.complete(
        l10n: l10n(),
        completed: st.completedCount,
        failed: st.failedCount,
        skipped: st.skippedCount,
      ),
    );
  }

  /// openSftp 失败（约定: 不 throw，迁移到 phase=error，MEDIUM#2）。
  void onBatchFailed() {
    publishState(
      DownloadState(
        phase: DownloadPhase.error,
        items: session.items,
        errorMessage: l10n().fileDownloadError,
      ),
    );
    unawaited(notificationSink.error(l10n: l10n()));
  }

  /// 检测到 SSH 断开。世代守卫已由队列侧完成。用 phase 守卫做唯一锁定
  /// （取消×断开的竞争），反映为令牌 cancel + phase=error + 失败原因通知。
  void onConnectionLost() {
    if (readState().phase != DownloadPhase.downloading) return;
    session.token?.cancel();
    publishState(
      readState().copyWith(
        phase: DownloadPhase.error,
        errorMessage: l10n().fileDownloadError,
      ),
    );
    // 更新失败原因的通知（保持到下一次 SSH 状态变化）。
    unawaited(
      notificationSink.failed(l10n: l10n(), error: l10n().sshConnectionLost),
    );
  }
}
