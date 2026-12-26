// 监听器与生命周期联动（session-lifecycle，迁移来源 L801-1034）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../l10n/l10n_ext.dart';
import '../../../../services/backend/domain/multiplexer_backend.dart';
import '../../../../services/network/network_monitor.dart';
import '../../../../providers/settings_provider.dart';
import '../../../../providers/ssh_provider.dart';
import '../../../../providers/tmux_provider.dart';
import 'session_env.dart';
import 'session_runtime.dart';

/// 负责 Provider 监听器与生命周期（poll pause/resume、keepScreenOn）。
///
/// root State 的 `WidgetsBindingObserver` 实现留在 root，这里
/// 提供「postFrame 初始化」「provider 订阅」「暂停/恢复」「keepScreenOn」的
/// 执行逻辑。订阅（ProviderSubscription）的注册由 root（P3）完成。
class SessionLifecycle {
  SessionLifecycle(this.env, this.runtime);

  final SessionEnv env;
  final SessionRuntimeController runtime;

  /// postFrame 初始化（`initState` 内的 postFrame 回调，迁移来源 L810-820）。
  ///
  /// 不 await 读取（fire-and-forget，保证首屏即时）。
  void initPostFrame() {
    setupListeners();
    env.onInitialConnect?.call();
    applyKeepScreenOn();
  }

  /// Provider 监听器设置（`_setupListeners`，迁移来源 L943-1034）。
  ///
  /// 注意：SSH/tmux/settings/network 这 4 个订阅由 root 用 `ref.listen` 完成，
  /// 这里只把响应逻辑（回调）注册到 `SessionHost`。
  void setupListeners() {
    // SSH 状态变化
    env.ref.listenManual<SshState>(sshProvider, (previous, next) {
      if (!env.host.isMounted || env.host.isDisposed) return;
      runtime.sshState = next;
      env.host.markNeedsBuild();

      // #125：在断线检测 / 重连失败的 error 迁移时显示通信错误面板。
      // 初次连接失败（previous 未连接 且 isReconnecting=false）
      // 由 connectAndSetup 侧的错误处理覆盖，不在此处理。
      if (previous != null &&
          previous.error != next.error &&
          next.error != null &&
          (previous.isConnected || next.isReconnecting || previous.hasError)) {
        env.host.showCommErrorPanel(
          title: previous.isConnected
              ? env.host.context.l10n.termConnectionLostTitle
              : env.host.context.l10n.termReconnectFailedTitle,
          body: env.host.context.l10n.termConnectionLostBody,
          detail: next.error!,
          onRetry: () => env.ref.read(sshProvider.notifier).reconnectNow(),
        );
      }
      // 只有真正恢复连接（isConnected）时才重置抑制状态并关闭面板。
      if (next.isConnected) {
        env.host.onConnectionRestored();
      }
      // 审计项 15：前台服务因通知权限被拒而没启动时提示一次。orchestrator 在
      // 一条连接里只置位一次这个标志，这里只响应它 false→true 的变化，所以
      // 同一个状态变化不会弹第二次。
      if (previous != null &&
          !previous.isNotificationPermissionDenied &&
          next.isNotificationPermissionDenied) {
        ScaffoldMessenger.of(env.host.context).showSnackBar(
          // 两句话还带着去系统设置的指引，默认的 4 秒读不完
          SnackBar(
            content: Text(env.host.context.l10n.notifPermissionDenied),
            duration: const Duration(seconds: 8),
          ),
        );
      }
      // 同步重连等待中的倒计时显示（非重连时关闭面板）。
      env.host.syncReconnectCountdown(
        isReconnecting: next.isReconnecting,
        isWaitingForNetwork: next.isWaitingForNetwork,
        nextRetryAt: next.nextRetryAt,
      );
    }, fireImmediately: true);

    // Tmux 状态变化（不需要父级 setState，由 Consumer widget watch）
    env.ref.listenManual<TmuxState>(tmuxProvider, (previous, next) {
      // no-op（Consumer widget 直接 watch）
    }, fireImmediately: true);

    // 设置变化（keepScreenOn / directInput / caret 重建 / autoResize）
    env.ref.listenManual<AppSettings>(settingsProvider, (previous, next) {
      if (!env.host.isMounted || env.host.isDisposed) return;
      if (previous?.keepScreenOn != next.keepScreenOn) {
        applyKeepScreenOn();
      }
      if (previous?.directInputEnabled != next.directInputEnabled) {
        runtime.directInputEnabled = next.directInputEnabled;
        env.host.markNeedsBuild();
      }
      if (next.isAutoResize &&
          (previous?.fontSize != next.fontSize ||
              previous?.zoomFactor != next.zoomFactor)) {
        final pane = env.ref.read(tmuxProvider).activePane;
        if (pane != null) {
          final fn = runtime.executeAutoResize;
          if (fn != null) {
            fn(pane);
          }
        }
      }
    }, fireImmediately: false);

    // 显式设置初始值
    runtime.directInputEnabled = env.ref
        .read(settingsProvider)
        .directInputEnabled;

    // 网络状态变化
    env.ref.listenManual<AsyncValue<NetworkStatus>>(networkStatusProvider, (
      previous,
      next,
    ) {
      if (!env.host.isMounted || env.host.isDisposed) return;
      final prevStatus = previous?.value;
      final nextStatus = next.value;
      if (prevStatus != nextStatus) {
        env.host.markNeedsBuild();
      }
    }, fireImmediately: true);

    // 重连成功时的处理
    final sshNotifier = env.ref.read(sshProvider.notifier);
    sshNotifier.onReconnectSuccess = env.onReconnectSuccess;

    // 常驻注册下载传输的 SnackBar 报告监听器
    env.afterListenersSetup?.call();
  }

  // ---------------------------------------------------------------------------
  // 生命周期（poll pause/resume、keepScreenOn、G2 恢复调度）
  // ---------------------------------------------------------------------------

  /// `_applyKeepScreenOn`（迁移来源 L933-942）。
  void applyKeepScreenOn() {
    final settings = env.ref.read(settingsProvider);
    if (settings.keepScreenOn && !runtime.isInBackground) {
      WakelockPlus.enable();
    } else {
      WakelockPlus.disable();
    }
  }

  /// `_pausePolling`（迁移来源 L908-917）。
  void pausePolling() {
    env.onPausePolling?.call();
    runtime.isInBackground = true;
    runtime.cancelPollTimers();
    WakelockPlus.disable();
  }

  /// `_resumePolling`（迁移来源 L918-933）。
  void resumePolling() {
    if (!runtime.isInBackground || env.host.isDisposed) return;
    runtime.isInBackground = false;
    // herdr：不启动 tmux 专用的树更新（A7）。从 server-down 停止状态
    // 恢复时要重新确认 server 已恢复再继续。这里只解除 pollingSuspended。
    runtime.resumePolling();
    runtime.startPolling();
    // TERM-LIFE-013：tmux 恢复每 10 秒一次的树更新（与 HEAD 相同）。
    if (runtime.backendKind != MultiplexerBackendKind.herdr) {
      runtime.startTreeRefresh?.call();
    }
    env.onResumePolling?.call();
    applyKeepScreenOn();
  }
}
