import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../../l10n/app_localizations.dart';

/// 传输（下载）通知更新入口。
///
/// 供 [DownloadNotifier]（lib/providers/download_provider.dart）调用，为便于测试替换而定义
/// 的抽象（测试替身：fake_ssh_foreground_task_service.dart）。
abstract class TransferNotificationService {
  /// 更新传输进度/完成/失败/取消的通知文本（仅更新文本）。
  /// [title] / [text] 为 null 的项视为「未变化」。
  /// 服务未启动或更新失败（`ServiceNotStartedException` 等）视为 no-op（尽力而为）。
  Future<void> updateTransferNotification({String? title, String? text});

  /// 停止服务。
  ///
  /// **DownloadNotifier 绝不可调用它**（传输过程中不停止用于保持 SSH 的前台服务）。
  /// SSH 断连时的停止只走现有的 ssh_provider 路径。将它放进接口是为了
  /// 提供观测点，让回归测试能验证「传输过程中不会调用 stopService」。
  Future<void> stopService();
}

/// 管理用于在后台保持 SSH 连接的前台服务（Foreground Service）
class SshForegroundTaskService implements TransferNotificationService {
  static final SshForegroundTaskService _instance =
      SshForegroundTaskService._internal();
  factory SshForegroundTaskService() => _instance;
  SshForegroundTaskService._internal();

  bool _cpu = false;
  bool _wifi = false;
  ({bool cpu, bool wifi})? _appliedLocks;
  ({bool cpu, bool wifi})? _initialLocks;
  Future<void> _lockQueue = Future.value();

  ForegroundTaskOptions get _taskOptions => ForegroundTaskOptions(
    eventAction: ForegroundTaskEventAction.nothing(),
    autoRunOnBoot: false,
    autoRunOnMyPackageReplaced: false,
    allowWakeLock: _cpu,
    allowWifiLock: _wifi,
  );

  /// 8.17.0 only reacquires native locks on service (re)start, not API_UPDATE.
  /// The task isolate owns no SSH/SFTP resources; those stay in the main isolate.
  Future<void> setPowerLocks({required bool cpu, required bool wifi}) {
    _cpu = cpu;
    _wifi = wifi;
    _lockQueue = _lockQueue.catchError((Object _) {}).then((_) async {
      if (!Platform.isAndroid || !_isRunning) return;
      final target = (cpu: _cpu, wifi: _wifi);
      if (_appliedLocks == target) return;
      final update = await FlutterForegroundTask.updateService(
        foregroundTaskOptions: _taskOptions,
      );
      if (update is! ServiceRequestSuccess) {
        throw StateError('Power options update failed: $update');
      }
      if (!_isRunning) return;
      final restart = await FlutterForegroundTask.restartService();
      if (restart is! ServiceRequestSuccess) {
        throw StateError('Power lock restart failed: $restart');
      }
      _appliedLocks = target;
    });
    return _lockQueue;
  }

  bool _isInitialized = false;
  bool _isRunning = false;
  String? _currentConnectionName;

  /// 服务是否正在运行
  bool get isRunning => _isRunning;

  /// 当前已连接的连接名称
  String? get currentConnectionName => _currentConnectionName;

  /// 初始化前台任务服务
  ///
  /// [l10n] 用于解析通知渠道名称/说明的本地化字符串。
  /// 通知渠道注册后不可修改，因此在首次初始化时传入按当前设置语言解析的
  /// [AppLocalizations]。
  Future<void> initialize({required AppLocalizations l10n}) async {
    if (_isInitialized) return;
    if (!Platform.isAndroid) {
      _isInitialized = true;
      return;
    }

    _initialLocks = (cpu: _cpu, wifi: _wifi);
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'muxpod_ssh_foreground',
        channelName: l10n.notifChannelName,
        channelDescription: l10n.notifChannelDescription,
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        playSound: false,
        visibility: NotificationVisibility.VISIBILITY_SECRET,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: _taskOptions,
    );

    _isInitialized = true;
  }

  /// 请求通知权限
  Future<bool> requestPermissions() async {
    if (!Platform.isAndroid) return true;

    // Android 13 及以上需要通知权限
    final notificationPermission =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notificationPermission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }

    return await FlutterForegroundTask.checkNotificationPermission() ==
        NotificationPermission.granted;
  }

  /// 通知权限是否已授予（只查询，不弹系统请求）。
  Future<bool> hasNotificationPermission() async {
    if (!Platform.isAndroid) return true;

    return await FlutterForegroundTask.checkNotificationPermission() ==
        NotificationPermission.granted;
  }

  /// SSH 连接时启动前台服务
  ///
  /// [l10n] 用于解析通知标题/正文与渠道名称/说明的
  /// 本地化字符串。调用方应传入
  /// `l10nForLanguage(ref.read(settingsProvider).language)`。
  Future<bool> startService({
    required String connectionName,
    required String host,
    required AppLocalizations l10n,
  }) async {
    if (!Platform.isAndroid) return true;
    if (_isRunning) return true;

    await initialize(l10n: l10n);

    final hasPermission = await requestPermissions();
    if (!hasPermission) {
      return false;
    }

    _currentConnectionName = connectionName;

    final result = await FlutterForegroundTask.startService(
      notificationTitle: l10n.notifSshConnectedTitle(connectionName),
      notificationText: l10n.notifHost(host),
      callback: _startCallback,
    );

    _isRunning = result is ServiceRequestSuccess;
    _appliedLocks = _initialLocks;
    await setPowerLocks(cpu: _cpu, wifi: _wifi);
    return _isRunning;
  }

  /// 更新通知文本
  Future<void> updateNotification({String? title, String? text}) async {
    if (!Platform.isAndroid || !_isRunning) return;

    await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
    );
  }

  /// 更新传输（下载）通知文本（实现 [TransferNotificationService]）。
  ///
  /// 仅更新进度 / 完成汇总 / 失败原因 / 取消的文本
  /// （flutter_foreground_task 8.17.0 的 `updateService` 只支持文本更新，
  /// 没有进度条 API）。通过 `_isRunning` 守卫使服务未启动时为 no-op，
  /// `ServiceNotStartedException`（与停止操作竞争等）捕获忽略按 no-op 处理
  /// （不影响传输本身，尽力而为）。
  @override
  Future<void> updateTransferNotification({String? title, String? text}) async {
    if (!Platform.isAndroid || !_isRunning) return;
    try {
      await FlutterForegroundTask.updateService(
        notificationTitle: title,
        notificationText: text,
      );
    } on ServiceNotStartedException {
      // 服务未启动（与停止操作竞争）时忽略并按 no-op 处理。
    }
  }

  /// SSH 断开时停止前台服务
  @override
  Future<void> stopService() async {
    if (!Platform.isAndroid || !_isRunning) return;

    _isRunning = false;
    await _lockQueue.catchError((Object _) {});
    await FlutterForegroundTask.stopService();
    _appliedLocks = null;
    _currentConnectionName = null;
  }

  /// 检查服务是否可运行
  Future<bool> canStartService() async {
    if (!Platform.isAndroid) return false;

    final permission =
        await FlutterForegroundTask.checkNotificationPermission();
    return permission == NotificationPermission.granted;
  }
}

/// 前台任务启动回调（接口要求必须实现，但 SSH 连接在主 isolate 管理）
@pragma('vm:entry-point')
void _startCallback() {
  FlutterForegroundTask.setTaskHandler(_SshTaskHandler());
}

/// 保持 SSH 连接的任务处理器（TaskHandler）
class _SshTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // SSH 连接在主 isolate 中管理，因此这里不做任何操作
    // 该处理器仅用于维持前台服务存活
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // 周期性事件（不使用）
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    // 服务销毁时的处理（按需清理）
  }

  @override
  void onNotificationButtonPressed(String id) {
    // 点击通知按钮时（不使用）
  }

  @override
  void onNotificationPressed() {
    // 点击通知时：将应用带回前台
    FlutterForegroundTask.launchApp();
  }

  @override
  void onNotificationDismissed() {
    // 通知被滑动移除时
  }
}
