import 'package:flutter_muxpod/services/background/foreground_task_service.dart';

/// [TransferNotificationService] 的测试替身。
///
/// 把通知更新的调用历史记录到 [updateCalls]，用于验证 DL provider 的通知联动
/// （进度 / 完成 / 失败 / 取消）。
///
/// - [serviceRunning] = false 模拟「服务未启动」（真实服务靠 `_isRunning`
///   守卫变成 no-op，复现该行为且不记录到 updateCalls）。
/// - [throwOnUpdate] = true 模拟「通知更新抛异常」（可验证调用方（DownloadNotifier）
///   是否把异常吞掉变成 no-op）。
class FakeSshForegroundTaskService implements TransferNotificationService {
  /// 调用历史（按 title/text 顺序记录）。
  final List<({String? title, String? text})> updateCalls = [];

  /// `stopService()` 被调用的次数（用于验证传输中不会停止）。
  int stopCalls = 0;

  /// 设为 false 时更新变成 no-op（模拟服务未启动）。
  bool serviceRunning = true;

  /// 设为 true 时更新会 throw（验证调用方是否吞掉异常）。
  bool throwOnUpdate = false;

  @override
  Future<void> updateTransferNotification({String? title, String? text}) async {
    if (throwOnUpdate) {
      throw StateError('notification update failed');
    }
    if (!serviceRunning) return; // 未启动时 no-op（与真实服务一致）。
    updateCalls.add((title: title, text: text));
  }

  @override
  Future<void> stopService() async {
    stopCalls++;
  }
}
