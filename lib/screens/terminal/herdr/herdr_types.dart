import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/backend/domain/multiplexer_pane.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/backend/domain/pane_frame_reader.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../services/herdr/herdr_resize_bridge.dart';
import '../../../services/herdr/herdr_snapshot_cache.dart';
import '../../../services/ssh/ssh_client.dart';
import '../../../services/tmux/commands/layout.dart';
import '../target_source.dart';

// inventory: TERM-ENUM-002
/// mutation 之后同步时的目标解析策略。
///
/// 应用约定：Herdr 的 mutation 原则上保持当前显示的 pane
/// （[preserveCurrent]，sticky）。但如果操作成功且伴随后端焦点移动
/// （如带 `--focus` 的 tab create），仅该次操作
/// 把显示切到后端的 focused pane（[followBackendFocus]）。
enum HerdrSyncTargetPolicy {
  /// 最优先保持当前显示的 pane（默认。split/rename/zoom/close 等）。
  preserveCurrent,

  /// 优先解析为当前 workspace 的焦点 tab → 焦点 pane。
  /// focused 信息缺失时返回 null，由调用方
  /// 回退到 [preserveCurrent]（sticky）（用于带 `--focus` 的 create）。
  followBackendFocus,
}

// inventory: TERM-SRC-002
/// herdr：返回固定 pane ID 的 [TargetSource]。
///
/// 持有连接时解析出的 pane ID。切换时由应用层
/// （[HerdrController.switchTarget]）通过 [setPaneId] 替换。
class HerdrTargetSource implements TargetSource {
  String _paneId;

  HerdrTargetSource(this._paneId);

  /// 替换显示目标的 pane ID（切换提交时调用）。
  void setPaneId(String paneId) {
    _paneId = paneId;
  }

  @override
  String? get currentPaneId => _paneId;
}

// inventory: TERM-EPOCH-000
/// herdr 显示目标的同一性（A3 改，epoch 比对）。
///
/// 不使用世代计数器。以 `HerdrSnapshotCache.epoch`（在 cache 内部 bump：
/// adapter 替换 / 强制重新获取）和 [HerdrTargetSource.currentPaneId]
/// （切换提交 [HerdrController.switchTarget]）两者作为同一性键，
/// 在异步 read 开始时与完成/应用时比对。不一致表示 await 期间
/// 发生了切换、重新解析或重连，应丢弃结果。
typedef HerdrTargetIdentity = ({
  HerdrSnapshotCache cache,
  int epoch,
  String? paneId,
});

// inventory: TERM-DISP-000
/// herdr 的显示状态（A9）。
///
/// 只持有 workspace/tab/pane 位置信息的不可变数据。内容
/// 与（`TerminalViewData` / view notifier）是两条线，由页面本地的
/// `HerdrDisplayData` notifier 持有。作为面包屑的输入。
class HerdrDisplayData {
  /// workspace 的显示标签（相当于请求时的 `TerminalScreen.sessionName`）。
  final String? workspaceLabel;

  /// workspace ID（例如 "w1"）。解析任务确定时设置。
  final String? workspaceId;

  /// 显示目标 pane 所属的 tab ID（例如 "w1:t1"）。
  ///
  /// 持有快照解析后的实际值（相当于 `HerdrPane.tabId` / `MultiplexerWindow.id`
  /// ）（L-1）。直接指定、经选择器等不经过快照解析的路径，
  /// 则从 pane ID 做 best-effort 推导（T11）。
  final String? tabId;

  /// tab 的显示名（相当于 `MultiplexerWindow.name` = `tab.label ?? tab.id`，M-4）。
  ///
  /// 在不经过解析的路径（直接指定、测试钩子）下为 null，
  /// 显示时回退到 [tabId]。
  final String? tabLabel;

  /// 显示目标 pane ID（例如 "w1:p1"）。
  final String? paneId;

  const HerdrDisplayData({
    this.workspaceLabel,
    this.workspaceId,
    this.tabId,
    this.tabLabel,
    this.paneId,
  });
}

/// pane indicator（右上角小地图）的绘制数据。
class HerdrPaneIndicatorData {
  /// 要绘制的 pane 列表（通用 domain 类型）。
  final List<MultiplexerPane> panes;

  /// 活动（显示中）的 pane ID。
  final String? activePaneId;

  const HerdrPaneIndicatorData({required this.panes, this.activePaneId});
}

/// 快照解析的结果（显示目标 pane + 所属 workspace/tab 的实际值）。
class HerdrResolvedTarget {
  const HerdrResolvedTarget({
    required this.paneId,
    this.workspaceId,
    this.tabId,
    this.tabLabel,
  });

  /// 显示目标 pane ID（例如 "w1:p1"）。
  final String paneId;

  /// pane 所属的 workspace ID（例如 "w1"）。snapshot 的实际值。
  final String? workspaceId;

  /// pane 所属的 tab ID（例如 "w1:t1"）。snapshot 的实际值。
  final String? tabId;

  /// pane 所属 tab 的显示名（相当于 `MultiplexerWindow.name`，M-4）。
  final String? tabLabel;
}

/// 从 pane ID（"w1:p1" / "w1:t1:p1"）best-effort 推导所属 tab ID。
///
/// 3 段格式返回 "w1:t1"，2 段格式返回 null（未知）。
String? herdrTabIdFromPaneId(String paneId) {
  final segments = paneId.split(':');
  if (segments.length >= 3) return segments.take(2).join(':');
  return null;
}

/// 返回 pane ID（例如 "w1:p1"）的面包屑显示名（'Pane N'）。
///
/// 从末尾段提取编号（"w1:p1" → "Pane 1"）。提取不到时
/// 返回 "Pane 0"。
String herdrPaneSegmentLabel(String paneId, AppLocalizations l10n) {
  final last = paneId.split(':').last;
  final digits = last.replaceAll(RegExp(r'\D'), '');
  final index = int.tryParse(digits) ?? 0;
  return l10n.termPaneLabel(index);
}

/// A10：herdr pane 的显示名（供三级选择器使用）。
///
/// 优先用当前目录（currentPath = cwd ?? foregroundCwd），没有则
/// 回退到 'Pane N'（index）。
String herdrPaneLabel(MultiplexerPane pane, AppLocalizations l10n) {
  final cwd = pane.currentPath;
  if (cwd != null && cwd.isNotEmpty) return cwd;
  return l10n.termPaneLabel(pane.index);
}

/// herdr 流程的外部依赖（由 root 实现）。不 import session。
///
/// herdr 子流程（setup / sync / selectors / resize / crud）
/// 从 `HerdrController` 拿到的最小过程集合。
abstract interface class HerdrHost {
  WidgetRef get ref;

  BuildContext get context;

  bool get isMounted;

  bool get isDisposed;

  MultiplexerBackendKind get backendKind;

  bool can(PaneCapabilities required);

  PaneWriter? get paneWriter;

  String? get paneId;

  HerdrSnapshotCache? get snapshotCache;

  HerdrDisplayData? get display;

  void setTargetPaneId(String paneId);

  void recordSwitchEvent(String event);

  HerdrTargetIdentity? captureIdentity();

  /// 诊断用：是否注入了 paneContentReader。
  bool get hasInjectedPaneContentReader;

  bool isCurrentIdentity(HerdrTargetIdentity? identity);

  ValueNotifier<HerdrDisplayData?> get displayNotifier;

  ValueNotifier<HerdrPaneIndicatorData?> get indicatorNotifier;

  /// 选择器展示的委托对象（ui 的 MultiplexerSheet 实现）。
  HerdrSheetHost? get sheetHost;

  /// 标签输入对话框（ui 的 HerdrLabelInputDialog）的委托。
  Future<String?> Function(HerdrLabelDialogArgs) get showLabelInputDialog;

  /// 连接设置（widget props）。
  String? get sessionId;

  String? get workspaceLabel;

  String? get initialPaneId;

  String? get lastPaneId;

  // ---- 执行相关（由 root/session 注入） ----
  void clearTmuxProvider();

  void recreateReaders();

  void resetTerminalMode();

  /// 清空 view + 首次滚动标记置 false（切换、setup 的副作用汇总）。
  void resetView();

  void boostPolling();

  void startPolling();

  void suspendPolling();

  void resumePolling();

  void attemptReconnect();

  /// 重建 herdr reader/cache/bridge（session `_recreatePaneReader` 的 herdr 分支）。
  PaneFrameReader? rebuildAfterClient(SshClient client);

  HerdrResizeBridge? get resizeBridge;

  bool get isResizing;

  void setResizing(bool value);

  void cancelPollTimer();

  // ---- herdr 内部的公开 API（controller 实现、流程可重入） ----
  Future<List<MultiplexerSession>?> fetchHerdrSessions({
    required bool force,
    required String eventLabel,
    required bool isTerminal,
  });

  void switchTarget(
    String paneId, {
    String? workspaceLabel,
    String? workspaceId,
    String? tabId,
    String? tabLabel,
  });

  Future<bool> syncAfterMutation({
    String eventLabel,
    HerdrSyncTargetPolicy policy,
  });

  void setIndicatorData(List<MultiplexerSession>? sessions);

  Future<void> handleMutationError(Object e, {required String operationLabel});
}

/// 选择器面板展示的委托契约（ui 侧实现，相当于 `_showMultiplexerSheet`）。
abstract interface class HerdrSheetHost {
  Future<void> show({
    required String title,
    required IconData icon,
    bool topExpected,
    required ConcurrentSelectorLoader load,
  });
}

/// 面板的异步内容生成（相当于 ui 的 asyncContent）。
typedef ConcurrentSelectorLoader = Future<HerdrSheetContent> Function();

/// 选择器面板的内容（ui 绘制用的 data）。
class HerdrSheetContent {
  const HerdrSheetContent({
    this.headerActions = const [],
    this.top,
    this.tiles = const [],
  });

  final List<HerdrSheetHeaderAction> headerActions;

  /// 分割预览（由 ui 的 PaneLayoutVisualizer 绘制）。
  final HerdrSheetTopData? top;

  final List<HerdrSheetTile> tiles;
}

/// 分割预览的输入数据（ui 用 [PaneLayoutVisualizer] 绘制）。
class HerdrSheetTopData {
  const HerdrSheetTopData({
    required this.window,
    this.activePaneId,
    required this.onSelectPane,
    this.onSplitPane,
  });

  final MultiplexerWindow window;
  final String? activePaneId;
  final ValueChanged<String> onSelectPane;
  final void Function(String paneId, SplitDirection direction)? onSplitPane;
}

class HerdrSheetHeaderAction {
  const HerdrSheetHeaderAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
}

class HerdrSheetTile {
  const HerdrSheetTile({
    required this.key,
    this.session,
    this.window,
    this.pane,
    this.title,
    this.subtitle,
    required this.isActive,
    required this.onTap,
    this.onRename,
    this.onClose,
    this.onResize,
    this.onLongPress,
  });

  final Key key;

  /// workspace 条目（此时 [title] 未使用）。
  final MultiplexerSession? session;

  /// tab 条目（此时 [title] 未使用，实际标签由 window.name 承担）。
  final MultiplexerWindow? window;

  /// pane 条目（[title] = pane 显示名（cwd 优先，A10））。
  final MultiplexerPane? pane;

  final String? title;
  final String? subtitle;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback? onRename;
  final VoidCallback? onClose;
  final VoidCallback? onResize;
  final VoidCallback? onLongPress;
}

/// 标签输入对话框（ui 的 HerdrLabelInputDialog）的参数。
class HerdrLabelDialogArgs {
  const HerdrLabelDialogArgs({
    required this.title,
    required this.labelText,
    required this.hintText,
    required this.confirmLabel,
    this.initialValue,
    this.allowEmpty = false,
  });

  final String title;
  final String labelText;
  final String hintText;
  final String confirmLabel;
  final String? initialValue;
  final bool allowEmpty;
}

/// 由选择器触发的对话框/操作（resize、crud 流程以回调注入）。
///
/// controller 生成的 bundle。选择器自身的逻辑（选择、切换）由
/// committer 负责，这里只委托对话框的启动（避免循环引用）。
abstract interface class HerdrDialogActions {
  void showResizePaneChooser(
    List<MultiplexerSession> sessions,
    MultiplexerWindow window,
  );

  void showResizeTerminal();

  void showCreateTabDialog(MultiplexerSession workspace);

  void showRenameTabDialog(MultiplexerSession workspace, MultiplexerWindow tab);

  void confirmCloseTab({
    required MultiplexerSession workspace,
    required MultiplexerWindow tab,
    required bool isLastTab,
  });

  void confirmKillPane({
    required String paneId,
    required String paneTitle,
    required bool isLastPane,
    required bool isLastTab,
  });

  void splitPane(String paneId, SplitDirection direction);
}
