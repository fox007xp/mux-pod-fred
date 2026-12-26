import '../l10n/app_localizations.dart';
import '../services/background/foreground_task_service.dart';
import '../services/sftp/file_entry.dart';

/// 负责组装传输通知文本（解析 l10n，含字节格式化）并以 fire-and-forget 方式发送。
///
/// 上层（[DownloadNotifier]）只传递语义事件（进度、完成、取消、
/// 失败、错误），文本组装、措辞与字节显示统一收拢到这里
/// （防止 M3 重复通知与措辞偏差）。发送失败静默忽略（不影响传输）。
class DownloadNotificationSink {
  DownloadNotificationSink({TransferNotificationService? notificationService})
    : _notification = notificationService ?? SshForegroundTaskService();

  /// 传输通知更新入口（测试中注入 FakeSshForegroundTaskService）。
  /// 默认使用现有的 SshForegroundTaskService（单例）。
  final TransferNotificationService _notification;

  /// 进度通知（与 100ms 节流 publish 同步，含 n/total、百分比、字节数与速度）。
  Future<void> progress({
    required AppLocalizations l10n,
    required int index,
    required int count,
    required int percent,
    required int receivedBytes,
    required String speedLabel,
  }) async {
    await _notify(
      l10n.notifDownloadProgress(
        index + 1,
        count,
        percent,
        _bytesLabel(receivedBytes),
        speedLabel,
      ),
    );
  }

  /// 完成汇总（成功 [completed] / 失败 [failed] / 跳过 [skipped]）。
  Future<void> complete({
    required AppLocalizations l10n,
    required int completed,
    required int failed,
    required int skipped,
  }) async {
    await _notify(l10n.notifDownloadComplete(completed, failed, skipped));
  }

  /// 用户取消通知。
  Future<void> cancelled({required AppLocalizations l10n}) async {
    await _notify(l10n.notifDownloadCancelled);
  }

  /// 更新失败原因通知（[error] 为 sshConnectionLost 等详细信息）。
  Future<void> failed({
    required AppLocalizations l10n,
    required String error,
  }) async {
    await _notify(l10n.notifDownloadFailed(error));
  }

  /// 整个批次错误通知（fileDownloadError）。
  Future<void> error({required AppLocalizations l10n}) async {
    await _notify(l10n.fileDownloadError);
  }

  /// 以尽力而为方式更新传输通知（失败忽略，不影响传输）。
  Future<void> _notify(String? text) async {
    try {
      await _notification.updateTransferNotification(text: text);
    } catch (_) {
      // 通知更新失败（包括服务未启动）视为 no-op（不影响传输本身）。
    }
  }

  /// 字节格式化（关注项 4：复用现有 [FileEntry.formattedSize]，不重复实现）。
  String _bytesLabel(int bytes) => FileEntry(
    name: '',
    fullPath: '',
    isDirectory: false,
    size: bytes,
  ).formattedSize;
}
