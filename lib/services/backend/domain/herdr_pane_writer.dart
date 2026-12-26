// inventory: HERDR-PANE-WRITER-000
/// herdr 的 [PaneWriter] 实现（包装 [HerdrAdapter] 的变更操作）。
///
/// Phase 2（T13/T14/T15）开启对应能力位，解禁与 tmux 对等的操作
/// （send-text / send-keys / focus / split / close / rename / zoom / resize /
/// 粘贴 / 图片传输 / workspace 与 tab CRUD）。`copyMode` 与
/// `absoluteResize` 设计上仍为 false（herdr 没有 copy-mode，缩放只支持
/// 相对分数，Q-04）。图片传输已在 T15 解禁（SFTP 上传由 provider 侧执行，
/// 路径通过 `pasteText` = `send-text` 注入）。
///
/// sendKey 通过 [PaneKeyMap] 把 tmux 按键名映射到 herdr 发送路径，**所有按键都有发送路径**
///（不存在「无法发送的按键」，Q-07）：
/// ① 原生支持键（F1-F12 / Enter / Tab / Space / Backspace / Escape / 方向键 /
///    C-c）→ `send-keys`
/// ② 不原生支持的键（Home/End/PgUp/PgDn/Delete/Insert、修饰键）→ 通过 `send-text`
///    发送转义序列
/// ③ 控制字符（C-d / C-x 等）→ 通过 `send-text` 直接发送控制字符本身
library;

import '../../herdr/herdr_adapter.dart';
import '../../herdr/herdr_keymap.dart';
import 'pane_writer.dart';
import 'wheel_encoder.dart';

// inventory: HERDR-PANE-WRITER-001
/// herdr 的 [PaneWriter] 实现。
class HerdrPaneWriter implements PaneWriter {
  HerdrPaneWriter(this._adapter);

  final HerdrAdapter _adapter;

  /// Phase 2（T13/T14/T15）解禁的操作能力。
  ///
  /// `copyMode` / `absoluteResize` 设计上为 false：
  /// - copyMode：herdr 没有 copy-mode（H7，用基于 `pane read` 历史的方式
  ///   替代，T15）
  /// - absoluteResize：herdr 只支持相对分数缩放（Q-04）
  ///
  /// `imageTransfer` 已在 T15 置为 true（Q-06）。SFTP 上传由
  /// `image_transfer_provider.dart` 直连 SSH 完成，与后端无关；
  /// 路径注入由 `_injectImagePath` → [pasteText]（`send-text`）完成。
  ///
  /// `wheelSend` 因 Phase 0 实测（B2：`send-text` 原样透传 SGR 与纯文本）
  /// 通过而为 true（见 `tool/tmux-sgr-baseline/baseline-report.md`，D11）。
  /// (b) 字符键经 sendText 透传也在同一实测中验证通过（L0-a #6）。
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
    copyMode: false,
    imageTransfer: true,
    workspaceCrud: true,
    tabCrud: true,
    absoluteResize: false,
    wheelSend: true,
  );

  /// 将 tmux 按键名映射为 herdr 发送路径（Q-07）。
  ///
  /// **所有按键都返回对应的发送路径**（不存在「无法发送的按键」）。
  @override
  HerdrKeyRoute mapSpecialKey(String tmuxKey) =>
      PaneKeyMap.mapSpecialKey(tmuxKey);

  /// 向窗格发送文本（`pane send-text`，成功时 stdout 为空，R7）。
  @override
  Future<void> sendText(String paneId, String text) async {
    await _adapter.sendText(paneId, text);
  }

  /// 按 tmux 按键名向窗格发送按键（Q-07 的三条路径）。
  ///
  /// 发送路径遵循 [mapSpecialKey] 的结果（原生键用 `send-keys`，
  /// 非原生键用 `send-text` 发转义序列，控制字符用 `send-text` 发控制字符本身）。
  @override
  Future<void> sendKey(String paneId, String tmuxKey) async {
    final route = mapSpecialKey(tmuxKey);
    switch (route) {
      case HerdrKeyRouteSendKeys(:final keyName):
        await _adapter.sendKey(paneId, keyName);
      case HerdrKeyRouteSendTextEscape(:final bytes):
        await _adapter.sendText(paneId, bytes);
      case HerdrKeyRouteSendTextControl(:final byte):
        await _adapter.sendText(paneId, String.fromCharCode(byte));
    }
  }

  /// 按方向切换焦点（`pane focus --direction`）。
  ///
  /// 没有相邻窗格（`changed:false` + `reason:"no_neighbor"`）视为软失败，
  /// 抛出 [PaneOperationNoopException]（UI 给出提示「该方向没有窗格」，
  /// S4/T19/T20），与 [resizePane] 的 no-op 处理模式一致。
  @override
  Future<void> focusPaneDirection(String paneId, String direction) async {
    final result = await _adapter.focusDirection(paneId, direction);
    if (!result.changed) {
      throw PaneOperationNoopException(
        operation: 'focusPaneDirection',
        reason: result.reason ?? 'no_neighbor',
      );
    }
  }

  /// 分割窗格（`pane split`，响应不含布局，因此通过快照同步刷新界面）。
  @override
  Future<void> splitPane(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
  }) async {
    await _adapter.splitPane(paneId, direction, ratio: ratio, cwd: cwd);
  }

  /// 关闭窗格（**破坏性关闭的唯一入口**，Q-03；目标不存在时抛
  /// [HerdrTargetNotFoundException]）。
  @override
  Future<void> closePane(String paneId) async {
    await _adapter.closePane(paneId);
  }

  /// 修改标签（`pane rename`）。
  @override
  Future<void> renamePane(String paneId, String label) async {
    await _adapter.renamePane(paneId, label);
  }

  /// 缩放（`pane zoom`，[mode]：`'toggle'` / `'on'` / `'off'`）。
  @override
  Future<void> zoomPane(String paneId, {String mode = 'toggle'}) async {
    await _adapter.zoomPane(paneId, mode: mode);
  }

  /// 相对分数调整大小（Q-04，`pane resize --direction --amount`）。
  ///
  /// 已到分割边界（`changed:false` + `reason:"unchanged"`）视为软失败，
  /// 抛出 [PaneOperationNoopException]（UI 给出提示，S4）。
  @override
  Future<void> resizePane(
    String paneId,
    String direction,
    double amount,
  ) async {
    final result = await _adapter.resizePane(paneId, direction, amount);
    if (!result.changed) {
      throw PaneOperationNoopException(
        operation: 'resizePane',
        reason: result.reason ?? 'unchanged',
      );
    }
  }

  /// 多行粘贴（Q-06：改用 `send-text` 实现，`send-text` 原样透传字节，
  /// G4 实测）。
  @override
  Future<void> pasteText(String paneId, String text) async {
    await _adapter.sendText(paneId, text);
  }

  // inventory: HERDR-PANE-WRITER-002
  /// 以 SGR / 转义序列透传方式发送滚轮滚动操作。
  ///
  /// 发送由 [WheelEncoder] 编码的 SGR 1006（kind=wheel）或 PgUp/PgDn
  ///（kind=key），通过 `pane send-text` 发出。`send-text` 原样透传字节
  ///（G4 实测），因此序列可原封不动送达应用（对应 B2 实测，D7）。
  /// 失败时抛 `HerdrCommandException`。
  @override
  Future<void> sendScroll(
    String paneId, {
    required ScrollSendKind kind,
    required bool up,
    required int ticks,
  }) async {
    final encoded = kind == ScrollSendKind.wheel
        ? WheelEncoder.encodeSgr(up: up, ticks: ticks)
        : WheelEncoder.encodePage(up: up, ticks: ticks);
    await _adapter.sendText(paneId, encoded);
  }

  // ===== 未支持或未接线（设计判断）=====

  /// 直接按 ID 选中窗格（herdr 没有单独的 `pane focus --pane <target>`
  /// 命令，OQ1）。
  ///
  /// herdr 中用方向 focus 加边缘迭代（[focusPaneDirection]）代替。
  /// UI 的 herdr 选择器走显示目标切换提交（`_switchHerdrTarget`），
  /// 不会调用本方法，因此明确抛类型化异常（R4/R9）。
  @override
  Future<void> selectPane(String paneId) => _unsupported('selectPane');

  /// 创建标签页（`herdr tab create`，Q-05）。
  ///
  /// [label] 与 [focus] 原样透传给 [HerdrAdapter.tabCreate]
  ///（label 对应快照 `tabs[].label` 的显示名，focus 控制创建后是否移动焦点）。
  @override
  Future<void> createTab(
    String workspaceId, {
    String? label,
    bool? focus,
  }) async {
    await _adapter.tabCreate(workspaceId, label: label, focus: focus);
  }

  /// 关闭标签页（`herdr tab close`，Q-05；目标不存在时抛
  /// [HerdrTargetNotFoundException]）。
  @override
  Future<void> closeTab(String tabId) async {
    await _adapter.tabClose(tabId);
  }

  /// 重命名标签页（`herdr tab rename`，Q-05）。
  @override
  Future<void> renameTab(String tabId, String label) async {
    await _adapter.tabRename(tabId, label);
  }

  /// 聚焦标签页（`herdr tab focus`，Q-05）。
  @override
  Future<void> focusTab(String tabId) async {
    await _adapter.tabFocus(tabId);
  }

  /// 创建工作区（`herdr workspace create`，Q-05）。
  @override
  Future<void> createWorkspace(String label) async {
    await _adapter.workspaceCreate(label: label);
  }

  /// 关闭工作区（`herdr workspace close`，Q-05；目标不存在时抛
  /// [HerdrTargetNotFoundException]）。
  @override
  Future<void> closeWorkspace(String workspaceId) async {
    await _adapter.workspaceClose(workspaceId);
  }

  /// 重命名工作区标签（`herdr workspace rename`，Q-05）。
  @override
  Future<void> renameWorkspace(String workspaceId, String label) async {
    await _adapter.workspaceRename(workspaceId, label);
  }

  /// 聚焦工作区（`herdr workspace focus`，Q-05）。
  @override
  Future<void> focusWorkspace(String workspaceId) async {
    await _adapter.workspaceFocus(workspaceId);
  }

  /// 图片传输（T15：已解禁）。
  ///
  /// 实际图片传输流程由两步组成：「SFTP 上传（`image_transfer_provider.dart`
  /// 直连 SSH 执行，与后端无关）→ `_injectImagePath` 用 [pasteText]
  ///（`send-text`）发送路径」，该过程需要 paneId。接口上的
  /// [PaneWriter.imageTransfer] 没有 paneId 参数，不会直接被调用，
  /// 因此明确抛类型化异常（正确路径是走 `_injectImagePath`，R4/R9）。
  @override
  Future<void> imageTransfer(String path) =>
      throw UnsupportedPaneOperationException(
        operation: 'imageTransfer',
        backend: 'herdr',
        message: '请通过 _injectImagePath（SFTP 上传 + send-text）路径传输图片',
      );

  Never _unsupported(String operation) =>
      throw UnsupportedPaneOperationException(
        operation: operation,
        backend: 'herdr',
        message: '该操作暂不受 herdr 支持',
      );
}
