import '../services/background/transfer_activity.dart';
import 'package:dartssh2/dartssh2.dart';

import '../services/sftp/sftp_download_service.dart';
import '../services/sftp/transfer_progress.dart';
import '../services/ssh/ssh_client.dart';
import 'download_batch_session.dart';
import 'download_state.dart';

/// 向 shell 报告队列执行事件的回调集合。
///
/// 不触碰 state / l10n / 通知，只报告发生的事件
/// （由 shell 负责更新 [DownloadState] 和发送 [DownloadNotificationSink] 通知）。
class DownloadQueueCallbacks {
  const DownloadQueueCallbacks({
    required this.onProgress,
    required this.onItemBoundary,
    required this.onBatchCompleted,
    required this.onBatchFailed,
    required this.onConnectionLost,
  });

  /// 条目进度（每分块汇报累计 done/total）。
  ///
  /// [batch] 是该队列的批次世代快照。忽略因 reset 等原因导致世代已推进的
  /// 在途回调的世代守卫，由接收报告的一方（shell）通过
  /// [DownloadBatchSession.updateItem] 执行（HIGH#1）。
  final void Function(int batch, int index, int doneBytes, int totalBytes)
  onProgress;

  /// 条目边界（重置速度统计区间）。
  final void Function() onItemBoundary;

  /// 队列完成的 publish（仅在 [DownloadQueueRunner.run] 的 `publishCompletion` 为真时）。
  final void Function() onBatchCompleted;

  /// openSftp 失败（契约：不抛异常、切换为 phase=error、MEDIUM#2）。
  final void Function() onBatchFailed;

  /// SSH 断开检测（downloading 期间的 phase 守卫与状态确定由 shell 负责）。
  final void Function() onConnectionLost;
}

/// 执行单批次的顺序 SFTP 下载队列（openSftp、SSH 断开监听、逐条目
/// try/catch、publishCompletion 策略）。
///
/// 不触碰状态迁移（[DownloadState]）、l10n 和通知，通过 [DownloadQueueCallbacks]
/// 报告进度、条目更新、完成、错误和断开。不变量由持有方 [DownloadBatchSession]
/// （带世代守卫的 [DownloadBatchSession.updateItem] 等）与世代快照核对来维持（M1/M2/M4、HIGH#1）。
///
/// - 批次开始时**对 token/世代/保存目标做本地快照**，通过世代不一致检测
///   reset() 等导致的批次失效并安全中止（在途 download 完成时不会把
///   items 更新／`!token.isCancelled` 写到旧批次上，HIGH#1）。
/// - SSH 断开监听：downloading 中收到 disconnected/error 时报告 [DownloadQueueCallbacks.onConnectionLost]
///   （token 取消 + phase=error 由 shell 执行，部分文件清理由 service 负责）。
/// - 取消与断开的竞争通过 phase 守卫做唯一锁定（在 shell 侧，先确定的一方优先；
///   service 侧 catch 在已是 cancelled 时也不覆盖为 error）。
/// - 逐条目 try/catch：失败记录 isError + 部分文件清理（service 已做）后继续。
/// - 每个条目通过 `destination.open(name, overwrite:)` 打开 [DownloadSink] 并作为
///   `openSink` 传给 service。队列结束时（finally）只对**自己的快照** destination
///   dispose 一次（iOS scope 释放与世代管理，M1）。
/// - [publishCompletion] 为 true（批量默认）时报告完成 publish，为 false（单个，M3）时
///   抑制上报，把最终状态确定交给调用方（[DownloadNotifier.startSingleTmpDownload]）
///   （防止中间 completed 泄漏和重复通知）。
/// - `openSftp()` 失败时不抛异常，报告 [DownloadQueueCallbacks.onBatchFailed] 并
///   进入 phase=error（MEDIUM#2，遵守「不抛异常」契约），同时释放保存目标（M2）。
class DownloadQueueRunner {
  DownloadQueueRunner({SftpDownloadService? service})
    : _service = service ?? SftpDownloadService();

  final SftpDownloadService _service;

  Future<void> run({
    required SshClient sshClient,
    required DownloadBatchSession session,
    required DownloadQueueCallbacks callbacks,
    bool publishCompletion = true,
  }) => TransferActivity.shared.run(
    () => _run(
      sshClient: sshClient,
      session: session,
      callbacks: callbacks,
      publishCompletion: publishCompletion,
    ),
  );

  Future<void> _run({
    required SshClient sshClient,
    required DownloadBatchSession session,
    required DownloadQueueCallbacks callbacks,
    bool publishCompletion = true,
  }) async {
    final batch = session.generation; // 批次快照（用于检测 reset）
    final token = session.token; // token 快照（避免空引用）
    final destination = session.destination; // 保存目标快照（队列执行期间不被释放）
    if (token == null || destination == null) return;

    final SftpClient sftp;
    try {
      sftp = await sshClient.openSftp();
    } catch (_) {
      // openSftp 失败（isConnected 检查与 openSftp 之间的断开竞态等）：按契约
      // 不向 UI 抛异常，而是进入 phase=error（避免卡死，MEDIUM#2）。
      if (session.isCurrent(batch)) {
        callbacks.onBatchFailed();
      }
      // 在进入 finally 之前 return，因此在这里也释放保存目标（M2）。
      await session.disposeDestination(batch: batch, destination: destination);
      return;
    }
    // 注意：不调用 sftp.close()（缓存共享的 SftpClient 按契约不允许调用方
    // 调用 close()，见 ssh_client.dart）。
    final sub = sshClient.connectionStateStream.listen((connState) {
      // 世代守卫：旧批次（取消至 finally 的窗口期）的监听器不能把新批次的
      // state 改写成 error（M4）。
      if (!session.isCurrent(batch)) return;
      if (connState != SshConnectionState.connected) {
        callbacks.onConnectionLost();
      }
    });
    session.setConnectionSub(sub);
    try {
      for (var i = 0; i < session.items.length; i++) {
        if (!session.isCurrent(batch)) return; // 若已被 reset 等失效则中止。
        if (token.isCancelled) break;
        final item = session.items[i];
        if (item.isSkipped) continue; // 决定跳过的条目从队列中排除（不传输）。
        try {
          final result = await _service.download(
            sftp: sftp,
            remotePath: item.remotePath,
            openSink: () =>
                destination.open(item.name, overwrite: item.overwrite),
            cancellation: token,
            onProgress: (done, total) =>
                callbacks.onProgress(batch, i, done, total),
          );
          if (!session.isCurrent(batch)) return; // 在途完成回调不触碰旧批次。
          // 条目完成立即上报（不参与 100ms 节流）。
          session.updateItem(
            i,
            (it) => it.copyWith(
              bytesReceived: result.bytesDownloaded,
              isCompleted: true,
              errorMessage: null,
            ),
            publish: true,
            batch: batch,
          );
        } on TransferCancelledException {
          // 取消/断开/reset。phase 已由 cancel()/断开处理器/reset() 确定，
          // 这里不覆盖（取消与断开唯一锁定，避免误覆盖 error）。
          break;
        } catch (e) {
          if (!session.isCurrent(batch)) return;
          // 条目级失败（传输错误、SSH 断开、写入 I/O 错误包括磁盘满）。
          // 部分文件已由 service 层清理，继续下一个条目。
          session.updateItem(
            i,
            (it) => it.copyWith(isError: true, errorMessage: '$e'),
            publish: true,
            batch: batch,
          );
        }
        // 条目边界：重置速度区间（避免整体速度显示偏低，Concern 27）。
        callbacks.onItemBoundary();
      }
      if (!session.isCurrent(batch)) return;
      if (!token.isCancelled) {
        // 单个批次（publishCompletion: false）不发布中间 completed
        // （M3：最终状态统一交给 startSingleTmpDownload 确定，避免重复通知）。
        if (publishCompletion) {
          callbacks.onBatchCompleted();
        }
      }
      // 取消/断开时保持已确定的 phase（cancelled/error）。
    } finally {
      await sub.cancel();
      session.clearConnectionSub(sub);
      // 释放本批次的保存目标（快照）。由于操作的是自己的快照而非字段，
      // 旧批次的 finally 不会误销毁新批次的保存目标（替换后的 _destination，M1 世代管理）。
      await session.disposeDestination(batch: batch, destination: destination);
    }
  }
}
