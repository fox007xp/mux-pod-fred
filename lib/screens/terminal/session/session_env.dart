// session-runtime 领域接收的外部依赖束（由 root State 创建并注入）。
//
// 职责: 把连接〜断开〜重连、poll、显示数据、autoResize、传输各 controller
// 所需的「framework / provider / 其他领域 API」集中到一处。
// - ref: 对各 provider 的单向访问
// - host: root State 的生命周期（mounted/_isDisposed/setState）与
//   widget 参数（props）的入口
// - pendingStore: C9 的 pending 显示目标存放处（root State 实现）
// - herdr / input / viewport: 其他领域（herdr / view-input）公开 API 的入口。
//
// 依赖方向: 本文件只做 session-runtime 到其他领域的单向回调注入。
// 不 import 其他领域的具体类（避免并行实现时依赖未完成代码）。
// 各回调的实现由 root State 在创建时接线。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/backend/domain/pane_frame_reader.dart'
    show PaneHyperlinks;
import '../../../services/tmux/tmux_facade.dart';

/// root State 生命周期与 widget 参数的入口。
abstract interface class SessionHost {
  bool get isMounted;
  bool get isDisposed;
  void markNeedsBuild();
  BuildContext get context;

  // ---- #125 断开 UX: 通往 root 持有的显示状态的桥 ----

  /// 显示通信错误面板（检测到断开、重连失败）。
  ///
  /// [onEditServer] 仅在认证失败时传入（作为面板的"编辑服务器"动作）。
  void showCommErrorPanel({
    required String title,
    required String body,
    required String detail,
    required Future<void> Function() onRetry,
    VoidCallback? onEditServer,
  });

  /// 关闭通信错误面板（点击 ×、连接恢复时）。
  void closeCommErrorPanel();

  /// 真正恢复连接时重置（解除抑制标志 + 关闭面板）。
  void onConnectionRestored();

  /// 同步重连等待中的倒计时。
  void syncReconnectCountdown({
    required bool isReconnecting,
    required bool isWaitingForNetwork,
    DateTime? nextRetryAt,
  });

  // widget 参数（props）
  String get connectionId;
  String? get sessionName;
  String? get sessionId;
  int? get lastWindowIndex;
  String? get lastPaneId;
  String? get deepLinkWindowName;
  int? get deepLinkPaneIndex;
  Object? get injectedPaneContentReader;
  Object? get herdrCacheClock;
  Object? get herdrCaretReader;
  Object? get herdrHyperlinkReader;
  Object? get bottomFollowEpsilon;
}

/// pending 显示目标（`_pendingTargetIdentity` / `_pendingCaret` /
/// `_pendingHyperlinks`）的存放处。
///
/// 值的生成与校验（epoch）由 herdr API 负责。本领域（session poll）
/// 写入这个 store，在 `_applyUpdate` 中读取。
///
/// [pendingHyperlinks]（herdr OSC 8 超链接实验功能）与
/// [pendingCaret] 同型（允许 null、不 throw、sync、副作用只体现在内部持有
/// 上）。委托实现在 `terminal_screen_ports.dart` 里。
abstract interface class PendingViewStore {
  Object? get pendingTargetIdentity;
  set pendingTargetIdentity(Object? value);
  dynamic get pendingCaret;
  set pendingCaret(dynamic value);
  PaneHyperlinks? get pendingHyperlinks;
  set pendingHyperlinks(PaneHyperlinks? value);
}

/// G5/G6: 传输流程的资源持有与释放入口。
abstract interface class TransferHost {
  bool get isMounted;
  bool get isDisposed;
  BuildContext get context;
}

/// herdr 领域提供的 API 入口（poll、重连、mutation 使用）。
///
/// 实现由 herdr controller（接线各方法）或 root State 注入。
abstract interface class SessionHerdrPort {
  Object? captureTargetIdentity();
  bool isCurrentTargetIdentity(Object? identity);
  Future<bool> reResolveAfterReconnect();
  Future<void> refreshPaneIndicatorFromCache();
  Future<void> handlePollError(Object error);
  void recordSwitchEvent(String event);
  Future<void> handleHerdrMutationError(Object error, {String? operationLabel});
  Future<void> syncAfterHerdrMutation({String? eventLabel});
  Object? get snapshotCache;
  dynamic get displayNotifier;
  dynamic get paneIndicatorNotifier;

  /// 重新生成 reader/writer / cache（由 session_readers 调用）。
  void rebuildReaders();

  /// 测试注入的 content reader 路径也会生成 herdr 快照 cache
  /// （与 HEAD 一致: injected reader 下也启用 epoch 校验与重新解析）。
  void rebuildInjectedReaderCache(Object client);

  /// 建立 herdr 会话（由 session_connection 调用）。
  Future<void> setupSession(Object client);
}

/// view-input 领域提供的 API 入口（poll、重连、应用显示时使用）。
///
/// 实现由 root State 接线 view-input 的 coordinator / port。
abstract interface class SessionInputPort {
  void resetTerminalMode();
  Future<void> flushInputQueue();
  void captureSelectUpdate({
    required String content,
    dynamic caret,
    PaneHyperlinks? hyperlinks,
    Object? targetIdentity,
  });
  dynamic takeBufferedUpdate();
  void handleTmuxCopyModeDetected();
  void handleTmuxCopyModeEnded();
  void scrollToCaret();
  void followToBottom();
  void selectPaneReset();
  bool get shouldFollowBottom;

  /// 是否处于手动选择模式（应用 select 缓冲的条件）。
  bool get isSelectManualActive;

  /// 记录最后观测到的 paneMode（flush 时做空确认，H4②）。
  void observePaneMode(String paneMode);

  /// scrollSend/select 的 source 是否为 none（自动进入 copy-mode 的条件，与 HEAD 一致）。
  bool get isScrollModeSourceNone;

  /// 是否为 normal 模式（follow-to-bottom 的条件，与 HEAD 一致）。
  bool get isNormalMode;

  /// 用户是否正在拖动滚动（follow-to-bottom 的条件，与 HEAD 一致）。
  bool get isUserScrollDragging;

  /// 是否检测到 copy-mode（scrollSend 中保持 source==none）。
  bool get isCopyModeActive;

  /// 是否处于 scrollSend 模式（poll 间隔上限 500ms 的条件）。
  bool get isScrollSendActive;
}

/// 经 AnsiTextView 的 GlobalKey 操作 viewport 的入口（C1）。
abstract interface class SessionViewportPort {
  void resetZoom();
}

/// session-runtime 接收的外部依赖束（由 root State 创建）。
class SessionEnv {
  SessionEnv({
    required this.ref,
    required this.host,
    required this.pendingStore,
    required this.transferHost,
    required this.herdr,
    required this.input,
    required this.viewport,
    required this.tmux,
    this.downloadSnackBarDisplay,
  });

  final WidgetRef ref;
  final SessionHost host;
  final PendingViewStore pendingStore;
  final TransferHost transferHost;
  final SessionHerdrPort herdr;
  final SessionInputPort input;
  final SessionViewportPort viewport;
  final TmuxFacade tmux;

  /// G6: 下载 SnackBar 的显示规格（ui 的纯函数，session→ui 单向）。
  /// 纯函数返回 null（不显示）时原样向上传 null（NG-1）。
  final DownloadDisplaySpec? Function(
    dynamic l10n,
    dynamic next,
    dynamic prevPhase,
  )?
  downloadSnackBarDisplay;

  /// `context.l10n` 的简化写法（不使用 l10n extension 的一侧也用它显示）。
  // ignore: unused_element
  dynamic get _unused => null;

  // ---- 由 root 接线的生命周期钩子 ----

  /// 由 root 设置: 首次开始连接（启动 `_connectAndSetup`）。
  void Function()? onInitialConnect;

  /// 由 root 设置: 重连成功（`onReconnectSuccess`）。
  void Function()? onReconnectSuccess;

  /// 由 root 设置: 监听器设置后的后续处理（注册传输监听器等）。
  void Function()? afterListenersSetup;

  /// 由 root 设置: 回到前台时（tree refresh 等）。
  void Function()? onResumePolling;

  /// 由 root 设置: 暂停轮询时（取消 herdr 滚动模式
  /// 链接读取的等待中获取等）。
  void Function()? onPausePolling;

  /// 由 root 设置: 断开时（取消 herdr 滚动模式
  /// 链接读取的等待中获取等）。
  void Function()? onDisconnect;
}

/// 下载 SnackBar 的显示规格（ui 纯函数的返回值）。
class DownloadDisplaySpec {
  const DownloadDisplaySpec({
    required this.message,
    required this.backgroundColor,
  });

  final String message;
  final dynamic backgroundColor;
}
