// ignore_for_file: use_build_context_synchronously

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/batch_destination_picker_provider.dart';
import '../../providers/download_provider.dart';
import '../../services/sftp/file_entry.dart';
import '../../services/sftp/overwrite_choice.dart';
import '../../widgets/dialogs/overwrite_confirm_dialog.dart';
import 'widgets/transfer_progress_sheet.dart';

/// 下载阶段协调对象（T10/T11）。
///
/// 统一持有 [downloadProvider] 阶段切换监听器（[attach]）与防止进度弹窗
/// 重复弹出的标志（`_sheetOpen`）。**不持有** `BuildContext`；依赖 context 的
/// 方法由调用方（root State）在每次调用时通过参数传入。
/// 方法参数中传入。
class FileBrowserDownloadFlow {
  FileBrowserDownloadFlow();

  late WidgetRef _ref;
  ProviderSubscription<DownloadState>? _sub;

  /// 防止进度弹窗重复弹出（避免 already-mounted 报错）。
  bool _sheetOpen = false;

  /// 注册阶段切换监听器（在 root 的 initState 中调用）。
  ///
  /// [onPhaseChanged] 仅在阶段变化时调用（进度 publish 不触发）。
  void attach(
    WidgetRef ref, {
    required void Function(DownloadPhase phase) onPhaseChanged,
  }) {
    _sub?.close();
    _ref = ref;
    _sub = ref.listenManual<DownloadState>(downloadProvider, (prev, next) {
      if (prev?.phase == next.phase) return;
      onPhaseChanged(next.phase);
    });
  }

  /// 注销监听器订阅（在 root 的 dispose 中调用）。
  void dispose() {
    _sub?.close();
    _sub = null;
    _sheetOpen = false;
  }

  /// 批量下载（T15）：选择列表 → 选择保存位置（一次）→ startDownloads →
  /// 依次传输。awaitingOverwrite → 覆盖确认、downloading → 进度弹窗由
  /// [attach] 的阶段监听器处理（复用现有 T10/T11 流程）。
  Future<void> startBatch(List<FileEntry> entries, BuildContext context) async {
    if (entries.isEmpty) return;
    final dest = await _ref.read(batchDestinationPickerProvider).pick();
    if (dest == null || !context.mounted) return; // 取消选择保存位置 → 保持 idle
    await _ref.read(downloadProvider.notifier).startDownloads(entries, dest);
  }

  /// 单文件下载：先下载到 tmp → exporting（系统另存为）→ completed/cancelled。
  /// 保存位置选择由系统弹窗（基础组件 SaveAsExporter）处理，故直接调用。
  Future<void> startSingle(FileEntry entry) async {
    await _ref.read(downloadProvider.notifier).startSingleTmpDownload(entry);
  }

  /// awaitingOverwrite：用基础确认弹窗一次性确认预扫描发现的同名冲突（🤝#5）。
  Future<void> handleAwaitingOverwrite(BuildContext context) async {
    final decisions = await collectOverwriteDecisions(context);
    if (!context.mounted) return;
    if (decisions == null) {
      // 返回 null（点击遮罩或按返回键关闭）= 中止操作 → 中止批次（不启动传输）。
      _ref.read(downloadProvider.notifier).reset();
      return;
    }
    await _ref
        .read(downloadProvider.notifier)
        .applyOverwriteDecisions(decisions);
  }

  /// downloading：显示进度弹窗（防止重复弹出；关闭弹窗后传输仍继续）。
  void showProgressSheet(BuildContext context) {
    if (_sheetOpen) return;
    _sheetOpen = true;
    showTransferProgressSheet(context).whenComplete(() {
      _sheetOpen = false;
    });
  }

  /// 覆盖确认流程：将 [DownloadState.collidingItems] 按文件逐个用
  /// 基础组件 [showOverwriteConfirmDialog]（批量模式 + 可应用到全部）确认。
  ///
  /// - 返回 null（点击遮罩/返回关闭）＝中止操作 → 由调用方中止批次（reset）。
  /// - `applyToAll == true` 表示对剩余所有冲突应用同一决定（基础契约 C-8）。
  /// - 结果以 `Map<name, OverwriteChoice>` 返回，由调用方传给 applyOverwriteDecisions。
  Future<Map<String, OverwriteChoice>?> collectOverwriteDecisions(
    BuildContext context,
  ) async {
    final decisions = <String, OverwriteChoice>{};
    final remaining = List.of(_ref.read(downloadProvider).collidingItems);
    while (remaining.isNotEmpty) {
      final item = remaining.removeAt(0);
      final result = await showOverwriteConfirmDialog(
        context,
        fileName: item.name,
        mode: OverwriteDialogMode.batch,
        showApplyToAll: true,
      );
      if (result == null) return null; // 中止操作 → 中止整个批次
      decisions[item.name] = result.choice;
      if (result.applyToAll) {
        for (final rest in remaining) {
          decisions[rest.name] = result.choice;
        }
        break;
      }
    }
    return decisions;
  }
}
