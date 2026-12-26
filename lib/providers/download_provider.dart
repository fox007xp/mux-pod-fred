import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_localizations.dart';
import '../l10n/l10n_lookup.dart';
import '../services/background/foreground_task_service.dart';
import '../services/download/download_destination.dart';
import '../services/download/file_destination.dart';
import '../services/download/save_as_exporter.dart';
import '../services/sftp/file_entry.dart';
import '../services/sftp/overwrite_choice.dart';
import '../services/sftp/sftp_download_service.dart';
import 'download_batch_session.dart';
import 'download_collision_resolver.dart';
import 'download_notification_sink.dart';
import 'download_progress_tracker.dart';
import 'download_publish_handler.dart';
import 'download_run_queue.dart';
import 'download_state.dart';
import 'settings_provider.dart';
import 'ssh_provider.dart';

export 'download_state.dart';

/// SFTP 下载状态管理（仅非 AutoDispose）的组装入口。
///
/// 编排下载流程并反映到 [DownloadState]。包括串行队列、冲突预扫描、单文件 tmp +
/// Save-As、批次世代管理（HIGH#1）、100ms 节流（R12）、SSH 断连监控。底层与状态
/// 逻辑及不变量（M1-M4）的细节见各协作者（[DownloadBatchSession] /
/// [DownloadQueueRunner] / [DownloadProgressTracker] / [DownloadCollisionResolver] /
/// [DownloadNotificationSink]）的文档注释。
class DownloadNotifier extends Notifier<DownloadState> {
  DownloadNotifier({
    DateTime Function()? clock,
    this.progressThrottle = const Duration(milliseconds: 100),
    TransferNotificationService? notificationService,
    SaveAsExporter? exporter,
  }) {
    _clock = clock ?? DateTime.now;
    _exporter = exporter ?? const FfdSaveAsExporter();
    _notificationSink = DownloadNotificationSink(
      notificationService: notificationService,
    );
    _progressTracker = DownloadProgressTracker(
      progressThrottle: progressThrottle,
      clock: _clock,
    );
  }

  final SftpDownloadService _service = SftpDownloadService();

  /// 「另存为」导出器（测试中注入 FakeSaveAsExporter）。
  late SaveAsExporter _exporter;

  /// 用于计算速度与节流判定的时钟（可测试注入）。
  late DateTime Function() _clock;

  /// state 进度更新的最小间隔。100ms 节流是传输任务层的职责。
  final Duration progressThrottle;

  /// 批次世代、取消令牌、条目、预留文件名与保存目标的管理者。
  late final DownloadBatchSession _session = DownloadBatchSession(
    onItemsPublished: (items) => state = state.copyWith(items: items),
  );

  /// 进度节流判定、EMA 速度及速度标签。
  late final DownloadProgressTracker _progressTracker;

  /// 通知文本的组装与发送（fire-and-forget）。
  late final DownloadNotificationSink _notificationSink;

  /// 文件名冲突解决（无状态，reserved 由 session 传入）。
  final DownloadCollisionResolver _collisionResolver =
      const DownloadCollisionResolver();

  /// 串行队列执行（事件通过 [_queueCallbacks] 回调上报）。
  late final DownloadQueueRunner _queueRunner = DownloadQueueRunner(
    service: _service,
  );

  /// 队列事件同步到 state + 发送通知（publish 流程）的辅助方法。
  late final DownloadPublishHandler _publisher = DownloadPublishHandler(
    session: _session,
    progressTracker: _progressTracker,
    notificationSink: _notificationSink,
    clock: _clock,
    l10n: () => _l10n,
    readState: () => state,
    publishState: (s) => state = s,
  );

  /// 队列事件在门面层的事件处理器集合。
  late final DownloadQueueCallbacks _queueCallbacks = DownloadQueueCallbacks(
    onProgress: _publisher.onProgress,
    onItemBoundary: _publisher.onItemBoundary,
    onBatchCompleted: _publisher.onBatchCompleted,
    onBatchFailed: _publisher.onBatchFailed,
    onConnectionLost: _publisher.onConnectionLost,
  );

  /// 按设置语言解析的本地化文案（用于通知文本，沿用现有惯例）。
  AppLocalizations get _l10n =>
      l10nForLanguage(ref.read(settingsProvider).language);

  @override
  DownloadState build() {
    ref.onDispose(() {
      _session.cancelConnectionSub();
    });
    return const DownloadState();
  }

  /// 开始整批下载（批量模式，基于 [DownloadDestination]）。
  ///
  /// 开头必定新建 [TransferCancelToken]，并**预先扫描同名冲突**
  /// （禁用同步 API）。有冲突 → 进入 awaitingOverwrite 并公开 [DownloadState.collidingItems]
  /// （不启动传输）；无冲突 → 启动串行队列。失败不抛异常，而是反映到 state。
  Future<void> startDownloads(
    List<FileEntry> entries,
    DownloadDestination destination,
  ) async {
    if (state.phase == DownloadPhase.downloading) {
      // 重入守卫：释放未被采用的保存目标（M2，尽力而为）。
      unawaited(_session.disposeOrphan(destination));
      return;
    }
    // 替换前先释放 awaitingOverwrite 中的旧保存目标（M2：防止引用丢失泄漏）。
    if (state.phase == DownloadPhase.awaitingOverwrite &&
        _session.destination != null) {
      unawaited(
        _session.disposeDestination(
          batch: _session.generation,
          destination: _session.destination,
        ),
      );
    }
    // 生成新令牌（复用会导致重入立即取消的 bug）。保存目标在检查前就设置好，
    // 确保即使未连接/提前 return 的路径也一定会释放（M2）。
    _session.begin(); // 新批次开始（使旧批次的在途回调失效）。
    _progressTracker.reset();
    _session.setDestination(destination);

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = DownloadState(
        phase: DownloadPhase.error,
        errorMessage: _l10n.fileDownloadError,
      );
      unawaited(_session.disposeDestination()); // 释放本批次的保存目标（M2）。
      return;
    }

    // 防御性排除目录。批次内目标名重复时自动重命名（追加 _1，由 reserved
    // 管理，LOW#3）。localPath 仅保存用于显示的 name（实际路径由 destination 管理）。
    final items = <DownloadItemState>[];
    for (final e in entries.where((entry) => !entry.isDirectory)) {
      final name = SftpDownloadService.sanitizeLocalName(e.fullPath);
      var resolved = name;
      if (!_session.reservedNames.add(resolved)) {
        resolved = await _collisionResolver.firstAvailableName(
          name,
          reserved: _session.reservedNames,
          existsIn: _session.existsInDestination,
        );
        _session.reservedNames.add(resolved);
      }
      items.add(
        DownloadItemState(
          remotePath: e.fullPath,
          name: resolved,
          localPath: resolved,
        ),
      );
    }
    _session.setItems(items);
    state = DownloadState(
      phase: DownloadPhase.selecting,
      items: _session.items,
    );

    // 同名冲突预扫描（传输开始前一次性确认，避免传输中途弹窗）。
    final colliding = await _collisionResolver.preScan(
      _session.items,
      existsIn: _session.existsInDestination,
    );
    if (colliding.isNotEmpty) {
      state = DownloadState(
        phase: DownloadPhase.awaitingOverwrite,
        items: _session.items,
        collidingItems: colliding,
      );
      return;
    }

    state = DownloadState(
      phase: DownloadPhase.downloading,
      items: _session.items,
    );
    await _queueRunner.run(
      sshClient: sshClient,
      session: _session,
      callbacks: _queueCallbacks,
    );
  }

  /// 将单个文件下载到 tmp 目录，再通过 Save-As 导出到用户选择的位置。
  ///
  /// 1. 写入 `getTemporaryDirectory()/sftp_download/<sanitizeLocalName>`（始终从 `_1` 开始编号）。
  /// 2. `phase=downloading` → 串行队列。单文件批次不 publish 队列中间的 completed
  /// （M3），最终结果（completed/cancelled/error）统一由本方法汇总。
  /// 3. 仅在全部成功时进入 `phase=exporting` → [SaveAsExporter.export]（非 null：completed +
  ///    `notifDownloadComplete(1,0,0)` / null: cancelled / throw: error）。
  /// 4. 导出后无论成功失败都删除 tmp 文件（尽力而为）。
  Future<void> startSingleTmpDownload(FileEntry entry) async {
    if (state.phase == DownloadPhase.downloading) return; // 重入守卫

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = DownloadState(
        phase: DownloadPhase.error,
        errorMessage: _l10n.fileDownloadError,
      );
      return;
    }

    // 生成新令牌（复用会导致重入立即取消的 bug）。
    _session.begin(); // 新批次开始（使旧批次的在途回调失效）。
    final batch = _session.generation;
    _progressTracker.reset();

    // 写入 tmp 目录。为避免冲突始终从 `_1` 开始编号（不覆盖上次崩溃留下的残留，
    // 见实现 firstAvailablePath）。
    final tmpDir = Directory(
      '${(await getTemporaryDirectory()).path}/sftp_download',
    );
    await tmpDir.create(recursive: true);
    final baseName = SftpDownloadService.sanitizeLocalName(entry.fullPath);
    final tmpPath = _collisionResolver.firstAvailablePath(
      '${tmpDir.path}/$baseName',
    );
    // 以编号后的 basename 作为保存名（使 open 目标与 tmpPath 一致）。
    final tmpName = tmpPath.substring(tmpPath.lastIndexOf('/') + 1);

    final item = DownloadItemState(
      remotePath: entry.fullPath,
      name: tmpName,
      localPath: tmpPath,
    );
    _session.setItems([item]);
    _session.setDestination(FileDestination(tmpDir.path));
    state = DownloadState(
      phase: DownloadPhase.downloading,
      items: _session.items,
    );
    // M3：单文件批次抑制队列中间的 completed publish（最终结果由本方法汇总）。
    // 消除 Save-As 确认前的中间 completed 与重复 notifDownloadComplete 通知。
    await _queueRunner.run(
      sshClient: sshClient,
      session: _session,
      callbacks: _queueCallbacks,
      publishCompletion: false,
    );

    if (!_session.isCurrent(batch)) return; // 被 reset 等操作失效时不执行导出。

    // 仅全部成功时进入 Save-As 导出。传输失败的最终状态（error）也在此处理
    // （M3：队列不 publish 中间 phase）。
    final done = _session.items[0];
    if (!done.isCompleted ||
        done.isError ||
        (_session.token?.isCancelled ?? true)) {
      // 防御性清理 tmp 残留（通常已由 sink.deletePartial 删除，尽力而为）。
      await _deleteTmpBestEffort(tmpPath);
      // 取消/断连时 cancel()/断连处理器已确定 phase，因此不覆盖
      // （仍处于 downloading 的只有传输失败的情况，在此确定单文件批次最终结果）。
      if (_session.isCurrent(batch) &&
          state.phase == DownloadPhase.downloading) {
        state = DownloadState(
          phase: DownloadPhase.error,
          items: _session.items,
          errorMessage: _l10n.fileDownloadError,
        );
        unawaited(_notificationSink.error(l10n: _l10n));
      }
      return;
    }

    state = DownloadState(
      phase: DownloadPhase.exporting,
      items: _session.items,
      speedLabel: state.speedLabel,
    );
    String? exported;
    try {
      exported = await _exporter.export(tmpPath);
    } catch (_) {
      // 导出失败（保存目标 I/O 错误等）进入 phase=error。
      if (_session.isCurrent(batch)) {
        state = DownloadState(
          phase: DownloadPhase.error,
          items: _session.items,
          errorMessage: _l10n.fileDownloadError,
        );
        unawaited(_notificationSink.error(l10n: _l10n));
      }
      return;
    } finally {
      // 导出后无论成功失败都删除 tmp（尽力而为）。
      await _deleteTmpBestEffort(tmpPath);
    }
    if (!_session.isCurrent(batch)) return;

    if (exported == null) {
      // Save-As 取消 → 中止传输（cancelled，状态已确定）。
      state = DownloadState(
        phase: DownloadPhase.cancelled,
        items: _session.items,
      );
      unawaited(_notificationSink.cancelled(l10n: _l10n));
      return;
    }

    // 用导出目标（返回的路径）更新 localPath 并进入 completed。
    _session.updateItem(
      0,
      (it) => it.copyWith(localPath: exported),
      publish: false,
      batch: batch,
    );
    state = DownloadState(
      phase: DownloadPhase.completed,
      items: _session.items,
      speedLabel: state.speedLabel,
    );
    unawaited(
      _notificationSink.complete(
        l10n: _l10n,
        completed: 1,
        failed: 0,
        skipped: 0,
      ),
    );
  }

  /// 应用覆盖确认结果并启动串行队列。
  ///
  /// `overwrite`：overwrite=true，截断复用目标同名文件。`rename`：用 `_1`
  /// 后缀分配空闲名称（destination.exists + 批次内 reserved，LOW#3），保持
  /// overwrite=true（避免 SAF 自动编号导致文件名不一致）。`skip`：从队列排除。
  Future<void> applyOverwriteDecisions(
    Map<String, OverwriteChoice> decisions,
  ) async {
    if (state.phase != DownloadPhase.awaitingOverwrite) return;

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = DownloadState(
        phase: DownloadPhase.error,
        errorMessage: _l10n.fileDownloadError,
      );
      // 释放 startDownloads 已设置的保存目标（M2：iOS 目录权限作用域）。
      unawaited(_session.disposeDestination());
      return;
    }

    final result = await _collisionResolver.resolveDecisions(
      decisions: decisions,
      items: _session.items,
      reserved: _session.reservedNames,
      existsIn: _session.existsInDestination,
    );
    if (result.cancelled) {
      // #40 批量模式下不使用的值。出于安全考虑中止整个批次（回到 idle，不启动传输）。
      _session.setItems(const []);
      unawaited(_session.disposeDestination());
      state = const DownloadState();
      return;
    }
    _session.setItems(result.items);
    state = DownloadState(
      phase: DownloadPhase.downloading,
      items: _session.items,
    );
    await _queueRunner.run(
      sshClient: sshClient,
      session: _session,
      callbacks: _queueCallbacks,
    );
  }

  /// 用户取消（同步、幂等）。phase 守卫（非 downloading 时 no-op）→
  /// 令牌 cancel → phase=cancelled。进行中的下载在分块边界抛出
  /// [TransferCancelledException]（部分文件删除由服务侧执行）。
  void cancel() {
    if (state.phase != DownloadPhase.downloading) return;
    _session.token?.cancel();
    state = state.copyWith(phase: DownloadPhase.cancelled);
    unawaited(_notificationSink.cancelled(l10n: _l10n));
  }

  /// 回到 idle（丢弃令牌、清空 items、重置 EMA、取消断连监控订阅）。
  ///
  /// 使批次失效（generation++），通过在途队列（[DownloadQueueRunner.run]）检测世代
  /// 不一致来安全中止（HIGH#1）。在途下载通过令牌 cancel 立即中断
  /// （部分删除在服务层）。未 dispose 的保存目标也在此释放（与队列 finally 之间
  /// 通过 disposed 标志防止重复释放，M1）。
  void reset() {
    final currentBatch = _session.generation; // 用于释放管理的旧批次世代号。
    final disposed = _session.destination;
    _session.invalidate(); // 批次失效 + 令牌 cancel + 取消订阅 + 清空 items。
    _progressTracker.reset();
    // 用明确世代释放，确保旧批次的 finally 不会碰到新批次的保存目标（M1）。
    unawaited(
      _session.disposeDestination(batch: currentBatch, destination: disposed),
    );
    state = const DownloadState();
  }

  /// 删除 tmp 文件（尽力而为，不抛异常）。
  Future<void> _deleteTmpBestEffort(String path) async {
    try {
      await File(path).delete();
    } catch (_) {
      // 残留文件忽略（删除失败不影响传输结果）。
    }
  }
}

/// 下载状态 provider（非 AutoDispose，页面销毁后传输继续）。
final downloadProvider = NotifierProvider<DownloadNotifier, DownloadState>(
  DownloadNotifier.new,
);
