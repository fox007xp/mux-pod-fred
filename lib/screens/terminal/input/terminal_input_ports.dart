/// 抽象 view-input 从 session-runtime / herdr / root 接收的输入
/// 中立 interface 组。
///
/// view-input 不 import 具体实现（`_TerminalScreenState` / session-runtime 的 controller /
/// herdr 的 API），全部通过这一组接口和 [TerminalViewportPort]
/// 交互。实现由 root State（即 session-runtime 的组合根）和 herdr
/// 领域提供。
library;

import '../../../services/backend/domain/pane_frame_reader.dart' show PaneCaret;
import '../../../services/backend/domain/pane_writer.dart' show PaneWriter;
import '../../../services/tmux/pane_navigator.dart' show SwipeDirection;

/// pane 发送的入口（由 session-runtime 实现）。
///
/// `_paneWriter` / `_targetSource?.currentPaneId` / SSH 连接状态、
/// `_boostPolling` / `_recordHerdrSwitchEvent` / tmux copy-mode 的直接调用
/// 全部汇总到这里。
abstract interface class TerminalPaneSendPort {
  /// 写入当前 pane（未连接、未获取时为 null）。
  PaneWriter? get paneWriter;

  /// 当前显示目标的 pane ID（经由 `_TargetSource`）。
  String? get currentPaneId;

  /// SSH 是否已连接（用于未连接时的入队/丢弃判定）。
  bool get isConnected;

  /// 临时提高显示更新频率（`_boostPolling`）。
  void boostPolling();

  /// 最小监控（A8 环形缓冲 + debugPrint）。
  void recordHerdrSwitchEvent(String event);

  /// tmux copy-mode 的目标（`tmuxProvider.notifier.currentTarget`，未连接时为 null）。
  String? get currentTmuxTarget;

  /// 进入 tmux copy-mode（`tmuxFacade.enterCopyModeNoWait` + boost）。
  Future<void> enterCopyMode(String target);

  /// 退出 tmux copy-mode（`tmuxFacade.cancelCopyModeNoWait` + boost）。
  Future<void> exitCopyMode(String target);
}

/// 按键发送、滑动、paste 的能力判定（由 root/session-runtime 实现）。
///
/// 对应 HEAD 中 `_can(const PaneCapabilities(...))` 的各个开关。
abstract interface class TerminalInputCapabilities {
  bool get canSendText;
  bool get canSendSpecialKey;
  bool get canFocusDirection;
  bool get canCopyMode;
  bool get canPaste;
  bool get canWheelSend;
}

/// 显示内容（`_viewNotifier`）与历史读取（由 session-runtime 实现）。
///
/// view-input 不直接触碰 `_TerminalViewData` / `_paneReader` / `_frameReader`，
/// 只通过这个 port 读写。
abstract interface class TerminalScrollbackPort {
  /// 是否可以读取历史（SSH 已连接 + reader 已获取）。
  bool get canRead;

  /// 当前显示内容（`_viewNotifier.value.content`）。
  String get displayedContent;

  /// 当前显示 pane 宽度（fit-zoom 用）。
  int get displayedPaneWidth;

  /// 当前显示 pane 高度（fit-zoom 用）。
  int get displayedPaneHeight;

  /// 当前显示的 caret（用于 C1 的 herdr caret 判定）。
  PaneCaret? get displayedCaret;

  /// scrollback 上限行数（`PaneHistoryPolicy` 已解析的值）。
  int get scrollbackLimit;

  /// 记录异步 read 开始前的显示目标同一性。
  Object? captureTargetIdentity();

  /// 一次性获取全部 scrollback（读不到时返回 null）。
  Future<String?> readScrollbackContent();

  /// 替换显示内容（`_viewNotifier.value = copyWith(content:)`）。
  void setDisplayedContent(String content);
}

/// 显示目标同一性校验（由 herdr API 实现，tmux 恒返回 true）。
abstract interface class TerminalTargetIdentityValidator {
  /// [identity]（`captureTargetIdentity` 的返回值）是否为当前显示目标。
  /// null（tmux 路径、cache 未生成）时恒为 true。
  bool isCurrent(Object? identity);
}

/// pane 导航（双指滑动 / navigableDirections、V5）。
///
/// tmux 由 session-runtime（`PaneNavigator` + `_selectPane`）实现，herdr 由
/// herdr 领域的 navigation API 实现。
abstract interface class TerminalNavigationPort {
  /// 是否为 herdr backend（`_backendKind == MultiplexerBackendKind.herdr`）。
  bool get isHerdr;

  /// tmux: 解析并选中相邻 pane。herdr: no-op（改用 focusPaneDirection）。
  Future<void> selectAdjacentPane(
    SwipeDirection direction, {
    required bool invert,
  });

  /// tmux: 相邻方向映射。herdr: 由布局矩形判定相邻关系。
  Map<SwipeDirection, bool>? navigableDirections({required bool invert});

  /// herdr: 方向聚焦（`pane focus --direction`）。tmux 为 no-op。
  Future<void> focusPaneDirection(SwipeDirection direction);
}

/// 对 root 的副作用通知（为避免协作对象持有 context 而改成 callback）。
abstract interface class TerminalInputHost {
  /// State 是否处于 mount 状态（`mounted`）。
  bool get isMounted;

  /// 是否已 dispose（`_isDisposed`，P0 之后为 true）。
  bool get isDisposed;

  /// 相当于 `setState(() {})`（模式切换后的单次重建）。
  void markNeedsBuild();

  /// 显示 FAB（`_scrollToBottomKey.currentState?.show()`）。
  void showScrollToBottomButton();

  /// 显示 `termInputQueueFull` SnackBar（不做多重抑制，与 HEAD 一致）。
  void notifyInputQueueFull();

  /// 显示 `termMultilineNeedsConnection` SnackBar。
  void notifyMultilineNeedsConnection();

  /// 显示 `termInputSendFailed` SnackBar（粘贴失败时提示用户重试）。
  void notifyInputSendFailed();

  /// herdr `invalid_key` 的防御性 SnackBar（T19、R9、与 HEAD 一致）。
  void notifyHerdrInvalidKey();
}
