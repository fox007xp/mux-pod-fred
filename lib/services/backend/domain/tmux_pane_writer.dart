// inventory: TMUX-PANE-WRITER-000
/// tmux 的 [PaneWriter] 实现（包装现有 [TmuxContract]，保持向后兼容）。
///
/// 消除 UI（`TerminalScreen`）直接调用 `tmuxFacade` + `tmuxExecutor` 的做法，
/// 把后端差异收口到 [PaneWriter]（R3：从结构上防止误发给已过期的 tmuxProvider）。
/// 所有操作都委托给现有的 [TmuxContract] 调用，**tmux 命令字符串与现有测试不变**
///（向后兼容）。
///
/// Phase 1（T8）只委托 UI 实际经过的操作（sendText / sendKey / selectPane /
/// splitPane / closePane / pasteText 及绝对尺寸 resize、bracketed paste），
/// 其余接口方法（Phase 2 才接入的 zoom / rename / 标签与工作区 CRUD /
/// 图片传输等）抛 [UnsupportedPaneOperationException]
///（与 Phase 0 的 `_Phase0PaneWriter` 相同的失败策略，R4/R9）。
library;

import '../../tmux/commands/layout.dart' show SplitDirection;
import '../../tmux/tmux_command_executor.dart';
import '../../tmux/tmux_contract.dart';
import 'pane_writer.dart';
import 'wheel_encoder.dart';

// inventory: TMUX-PANE-WRITER-001
/// tmux 的 [PaneWriter] 实现。
class TmuxPaneWriter implements PaneWriter {
  /// [facade] 通常是 [TmuxFacade]（全局 `tmuxFacade`），测试中可注入
  /// 记录型 fake。[executor] 是当前 SSH 连接的 [TmuxCommandExecutor]
  ///（`SshClient.tmuxExecutor`）。
  TmuxPaneWriter(this._facade, this._executor);

  final TmuxContract _facade;
  final TmuxCommandExecutor _executor;

  /// tmux 具备全部操作能力，UI 按此能力（`_can` 判断）启用各项操作。
  ///
  /// `wheelSend` 因 Phase 0 实测（B1：`send-keys -l` 透传 SGR）通过
  /// 而为 true（见 `tool/tmux-sgr-baseline/baseline-report.md`，D11）。
  @override
  PaneCapabilities get capabilities => const PaneCapabilities(
    sendText: true,
    sendKeys: true,
    focus: true,
    split: true,
    close: true,
    rename: true,
    zoom: true,
    resize: true,
    paste: true,
    copyMode: true,
    imageTransfer: true,
    workspaceCrud: true,
    tabCrud: true,
    absoluteResize: true,
    wheelSend: true,
  );

  /// tmux 所有按键都能通过 send-keys 发送，因此返回同名按键的 send-keys 路径
  ///（Q-07 的转换表仅供 herdr 使用，见 [PaneKeyMap]）。
  @override
  HerdrKeyRoute mapSpecialKey(String tmuxKey) =>
      HerdrKeyRoute.sendKeys(tmuxKey);

  // ===== 委托实现（Phase 1 中 UI 经过的操作）=====

  /// 原样发送文本（`send-keys -l`，相当于原 `_sendKeyData`）。
  @override
  Future<void> sendText(String paneId, String text) =>
      _facade.sendKeysNoWait(_executor, paneId, text, literal: true);

  /// 按 tmux 按键名发送特殊键（`send-keys`，相当于原 `_sendSpecialKey`）。
  /// 由于 tmux 能原样发送所有按键，这里不使用 `mapSpecialKey` 转换。
  @override
  Future<void> sendKey(String paneId, String tmuxKey) =>
      _facade.sendKeysNoWait(_executor, paneId, tmuxKey, literal: false);

  /// 选中窗格（`select-pane` + focus-in，相当于原 `_selectPane`）。
  ///
  /// 注：现有 UI 还会发送 `previousPaneId` 对应的 focus-out（`\x1b[O`），
  /// 但 [PaneWriter] 接口没有 previousPaneId 参数，故省略
  ///（属于向后兼容范围内可接受的最小改动，保留 select-pane / focus-in）。
  @override
  Future<void> selectPane(String paneId) =>
      _facade.selectPane(_executor, paneId);

  /// 分割窗格（`split-window`）。[direction]：`'right'` → 水平（-h），
  /// `'down'` → 垂直（-v）；[ratio] 换算为百分比参数（-p）。
  @override
  Future<void> splitPane(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
  }) {
    final tmuxDirection = direction == 'right'
        ? SplitDirection.horizontal
        : SplitDirection.vertical;
    return _facade.splitPane(
      _executor,
      target: paneId,
      direction: tmuxDirection,
      startDirectory: cwd,
      percentage: ratio == null ? null : (ratio * 100).round(),
    );
  }

  /// 关闭窗格（`kill-pane`，破坏性关闭的唯一入口，Q-03）。
  @override
  Future<void> closePane(String paneId) => _facade.killPane(_executor, paneId);

  /// 多行粘贴（`load-buffer` + `paste-buffer`，相当于原 `_sendMultilineText`，
  /// 支持 bracketed paste）。
  @override
  Future<void> pasteText(String paneId, String text) =>
      _facade.pasteText(_executor, target: paneId, text: text);

  // inventory: TMUX-PANE-WRITER-002
  /// 以 SGR / 转义序列透传方式发送滚动操作。
  ///
  /// 发送由 [WheelEncoder] 编码的 SGR 1006（kind=wheel）或 PgUp/PgDn
  ///（kind=key），通过 `send-keys -l`（literal: true）发出。与现有 [sendText]
  ///（L62 的 `sendKeysNoWait` 字面量路径）同型，tmux 不按按键名解析，
  /// 字节序列原样送达应用（D7）。失败时抛 `TmuxCommandException`
  ///（`SshConnectionError` 的子类）。
  @override
  Future<void> sendScroll(
    String paneId, {
    required ScrollSendKind kind,
    required bool up,
    required int ticks,
  }) {
    final encoded = kind == ScrollSendKind.wheel
        ? WheelEncoder.encodeSgr(up: up, ticks: ticks)
        : WheelEncoder.encodePage(up: up, ticks: ticks);
    return _facade.sendKeysNoWait(_executor, paneId, encoded, literal: true);
  }

  // ===== tmux 特有方法（[PaneWriter] 接口无法表达的操作）=====

  /// 绝对尺寸调整（指定 cols/rows，相当于原 `_handleResizePane`）。
  ///
  /// [PaneWriter.resizePane] 是相对分数语义（herdr，Q-04），因此 tmux 的
  /// 绝对尺寸调整委托到这个 tmux 特有方法。调用方需用 `absoluteResize`
  /// 能力位（`_can`）做前置判断。
  Future<void> resizePaneAbsolute(String paneId, {int? cols, int? rows}) =>
      _facade.resizePane(_executor, paneId, cols: cols, rows: rows);

  /// bracketed paste（图片路径注入的原有 tmux 路径，相当于 `_injectImagePath`）。
  Future<void> sendBracketedPaste({
    required String paneId,
    required String path,
    bool autoEnter = false,
    bool bracketedPaste = true,
  }) => _facade.sendBracketedPaste(
    _executor,
    paneId: paneId,
    path: path,
    autoEnter: autoEnter,
    bracketedPaste: bracketedPaste,
  );

  // ===== 尚未接线的方法（Phase 2 引入；当前 tmux UI 走 PaneNavigator 或原有
  // facade 直调，不会通过接口方法调用这些方法）=====

  @override
  Future<void> focusPaneDirection(String paneId, String direction) =>
      _unsupported('focusPaneDirection');

  @override
  Future<void> renamePane(String paneId, String label) =>
      _unsupported('renamePane');

  @override
  Future<void> zoomPane(String paneId, {String mode = 'toggle'}) =>
      _unsupported('zoomPane');

  @override
  Future<void> resizePane(String paneId, String direction, double amount) =>
      _unsupported('resizePane');

  @override
  Future<void> createTab(String workspaceId, {String? label, bool? focus}) =>
      _unsupported('createTab');

  @override
  Future<void> closeTab(String tabId) => _unsupported('closeTab');

  @override
  Future<void> renameTab(String tabId, String label) =>
      _unsupported('renameTab');

  @override
  Future<void> focusTab(String tabId) => _unsupported('focusTab');

  @override
  Future<void> createWorkspace(String label) => _unsupported('createWorkspace');

  @override
  Future<void> closeWorkspace(String workspaceId) =>
      _unsupported('closeWorkspace');

  @override
  Future<void> renameWorkspace(String workspaceId, String label) =>
      _unsupported('renameWorkspace');

  @override
  Future<void> focusWorkspace(String workspaceId) =>
      _unsupported('focusWorkspace');

  @override
  Future<void> imageTransfer(String path) => _unsupported('imageTransfer');

  Never _unsupported(String operation) =>
      throw UnsupportedPaneOperationException(
        operation: operation,
        backend: 'tmux',
        message: '该操作在 tmux 中尚未接入（计划在 Phase 2 引入）',
      );
}
