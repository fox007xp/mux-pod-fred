/// pane 操作的通用 domain（write 侧抽象）。
///
/// 与 read 侧的 [PaneContentReader]（`pane_content_reader.dart`）成对的
/// write 抽象。tmux（`TmuxPaneWriter`）与 herdr（`HerdrPaneWriter`）
/// 两个实现都实现该 interface，从而在 UI（`TerminalScreen`）中
/// 消除后端分支（R3：针对误发到 stale tmuxProvider 的结构性对策）。
library;

import 'wheel_encoder.dart';

/// 表示不支持的操作的异常。
///
/// 当调用后端不具备的操作（例如 herdr 的绝对值 resize、copy-mode）时，
/// 由 [PaneWriter] 实现抛出。UI 捕获该异常后
/// 用于 SnackBar 提示或禁用按钮（R4/R9：不再吞掉失败）。
class UnsupportedPaneOperationException implements Exception {
  /// 不支持的操作名（例如 "absoluteResize" / "copyMode"）。
  final String operation;

  /// 后端名（例如 "herdr" / "tmux"）。
  final String backend;

  /// 面向用户的提示文案（可选）。
  final String? message;

  const UnsupportedPaneOperationException({
    required this.operation,
    required this.backend,
    this.message,
  });

  @override
  String toString() => 'UnsupportedPaneOperationException($backend.$operation)';
}

/// 表示操作已执行但状态未变化（soft 失败）的异常。
///
/// herdr 的 resize 返回 `changed:false`（超出分割边界）、focus 返回
/// `reason:"no_neighbor"`（无相邻 pane）等情况下，由 [PaneWriter] 实现
/// 抛出。该异常意在表达**信息通知（S4）而非失败（错误）**，
/// UI 捕获后显示 SnackBar（信息）。
class PaneOperationNoopException implements Exception {
  /// 操作名（例: `"resizePane"` / `"focusPaneDirection"`）。
  final String operation;

  /// 响应的 `reason`（`"unchanged"` / `"no_neighbor"` 等，没有则为 null）。
  final String? reason;

  const PaneOperationNoopException({required this.operation, this.reason});

  @override
  String toString() =>
      'PaneOperationNoopException($operation, reason: $reason)';
}

/// 按键发送路径。
///
/// [PaneWriter.mapSpecialKey] 把 tmux 键名转换成 herdr 发送路径后
/// 得到的 sealed 值类型。3 条路径（send-keys / send-text 转义 /
/// send-text 控制字符）基于 T0 实测
/// （`tool/herdr-mutation-baseline/mutation-baseline-report.md`）。
sealed class HerdrKeyRoute {
  const HerdrKeyRoute();

  /// 用 `herdr pane send-keys <PANE> <KEY>` 发送的路径。
  ///
  /// 用于 T0 实测 1-a 中被接受的键（F1-F12 / Enter / Tab / Space / Backspace / BS /
  /// Escape / 方向键 / C-c）。
  const factory HerdrKeyRoute.sendKeys(String keyName) =
      HerdrKeyRouteSendKeys._;

  /// 用 `herdr pane send-text <PANE> <BYTES>` 发送转义序列的
  /// 路径。
  ///
  /// 用于替代 send-keys 拒绝的键（Home/End/PgUp/PgDn/Delete/Insert、修饰键等）。
  /// send-text 是二进制原样透传（G4 实测），所以序列会原封不动
  /// 到达应用（T0 实测②）。
  const factory HerdrKeyRoute.sendTextEscape(String bytes) =
      HerdrKeyRouteSendTextEscape._;

  /// 用 `herdr pane send-text <PANE> <BYTE>` 发送控制字符（0x00-0x1f / 0x7f）的
  /// 路径。
  ///
  /// C-d=0x04 / C-x=0x18 等 C-* 控制字符（T0 实测③）。
  const factory HerdrKeyRoute.sendTextControl(int byte) =
      HerdrKeyRouteSendTextControl._;
}

/// [HerdrKeyRoute.sendKeys] 的实体（`send-keys` 接受的键名）。
final class HerdrKeyRouteSendKeys extends HerdrKeyRoute {
  /// 传给 herdr `send-keys` 的键名。
  final String keyName;

  const HerdrKeyRouteSendKeys._(this.keyName);
}

/// [HerdrKeyRoute.sendTextEscape] 的实体（`send-text` 转义序列）。
final class HerdrKeyRouteSendTextEscape extends HerdrKeyRoute {
  /// 要发送的字节序列（例如 `\x1b[H` = Home）。
  final String bytes;

  const HerdrKeyRouteSendTextEscape._(this.bytes);
}

/// [HerdrKeyRoute.sendTextControl] 的实体（`send-text` 控制字符）。
final class HerdrKeyRouteSendTextControl extends HerdrKeyRoute {
  /// 要发送的控制字符字节值（例如 0x04 = C-d）。
  final int byte;

  const HerdrKeyRouteSendTextControl._(this.byte);
}

/// 后端的操作能力集合。
///
/// UI 用 `_can(capability)` 决定操作可用/禁用。因为布尔值的笼统判定
/// 无法表达按操作粒度的开放/屏蔽（H4 等价性测试），
/// 所以把按操作的判定收敛到这个值里。判定是纯数据，无副作用。
class PaneCapabilities {
  /// 是否支持发送文本（`send-text`）。
  final bool sendText;

  /// 是否支持发送特殊键（`send-keys` / 转义 / 控制字符）。
  final bool sendKeys;

  /// 是否支持焦点移动（方向 focus / 直接选择）。
  final bool focus;

  /// 是否支持分割（split）。
  final bool split;

  /// 是否支持关闭。
  final bool close;

  /// 是否支持重命名。
  final bool rename;

  /// 是否支持 zoom。
  final bool zoom;

  /// 是否支持 resize。
  final bool resize;

  /// 是否支持 paste（多行粘贴）。
  final bool paste;

  /// 是否支持 copy-mode（历史选择模式）。
  final bool copyMode;

  /// 是否支持图片传输。
  final bool imageTransfer;

  /// 是否支持 workspace CRUD。
  final bool workspaceCrud;

  /// 是否支持 tab CRUD。
  final bool tabCrud;

  /// 是否支持绝对值 resize（指定 cols/rows）。
  ///
  /// herdr 只支持相对分数，因此为 false（Q-04）。
  final bool absoluteResize;

  // inventory: PANE-WRITER-000
  /// SGR 1006 滚轮发送（[PaneWriter.sendScroll] 的 kind=wheel）是否
  /// **已验证可用**。
  ///
  /// 只有在 Phase 0（`tool/tmux-sgr-baseline/`）中确认 SGR 可原样透传（B1 / B2）的
  /// backend 才置为 true（D11 门控）。初始值为 false，
  /// 实测之前无论配置值如何都回退到 kind=key（PgUp/PgDn）。
  final bool wheelSend;

  const PaneCapabilities({
    this.sendText = false,
    this.sendKeys = false,
    this.focus = false,
    this.split = false,
    this.close = false,
    this.rename = false,
    this.zoom = false,
    this.resize = false,
    this.paste = false,
    this.copyMode = false,
    this.imageTransfer = false,
    this.workspaceCrud = false,
    this.tabCrud = false,
    this.absoluteResize = false,
    this.wheelSend = false,
  });
}

/// pane 操作的 write 抽象（tmux / herdr 通用）。
///
/// 不支持的操作会 throw [UnsupportedPaneOperationException]。
/// 失败时抛出各实现自己的异常（`TmuxCommandException` / `HerdrCommandException` /
/// [HerdrTargetNotFoundException] 等）。
abstract interface class PaneWriter {
  /// 该后端具备的操作能力。
  PaneCapabilities get capabilities;

  /// 把 tmux 键名转换成发送路径。
  ///
  /// **所有键都会返回发送路径**（不存在「无法发送的键」，Q-07）。herdr 用
  /// `PaneKeyMap` 转换，tmux 返回同名键的 send-keys。
  HerdrKeyRoute mapSpecialKey(String tmuxKey);

  /// 向 [paneId] 发送文本。
  Future<void> sendText(String paneId, String text);

  /// 向 [paneId] 发送 tmux 键名的按键。
  ///
  /// 发送路径遵循 [mapSpecialKey] 的结果（send-keys / send-text
  /// 转义 / send-text 控制字符）。
  Future<void> sendKey(String paneId, String tmuxKey);

  /// 选中（聚焦）[paneId]。
  Future<void> selectPane(String paneId);

  /// 把焦点从 [paneId] 移到 [direction] 方向的相邻 pane。
  ///
  /// [direction]: `'up'` / `'down'` / `'left'` / `'right'`。
  Future<void> focusPaneDirection(String paneId, String direction);

  /// 把 [paneId] 向 [direction] 方向分割。
  ///
  /// [direction]: `'right'` / `'down'`。
  Future<void> splitPane(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
  });

  /// 关闭 [paneId]（破坏性 close 的唯一路径，Q-03）。
  Future<void> closePane(String paneId);

  /// 把 [paneId] 的标签改成 [label]。
  Future<void> renamePane(String paneId, String label);

  /// zoom [paneId]。
  ///
  /// [mode]: `'toggle'` / `'on'` / `'off'`。
  Future<void> zoomPane(String paneId, {String mode = 'toggle'});

  /// 把 [paneId] 向 [direction] 方向 resize [amount]。
  ///
  /// [amount] 是相对分数（herdr）。绝对值 resize 会抛
  /// [UnsupportedPaneOperationException]（Q-04）。
  Future<void> resizePane(String paneId, String direction, double amount);

  /// 在 [workspaceId] 下创建 tab。
  ///
  /// [label] 与 [focus] 是 **herdr 专用**选项（tmux 走 `createWindow`
  /// 这条独立路径创建 window，两个参数都不使用）：
  /// - [label]：新 tab 的显示标签。为 null 时使用 herdr 的默认名
  ///   （省略 `herdr tab create --label`）。
  /// - [focus]：true 表示 `--focus`（创建后焦点移到新 tab），false 表示
  ///   `--no-focus`，null 表示省略（herdr 默认：焦点不变）。
  Future<void> createTab(String workspaceId, {String? label, bool? focus});

  /// 关闭 [tabId]。
  Future<void> closeTab(String tabId);

  /// 修改 [tabId] 的标签。
  Future<void> renameTab(String tabId, String label);

  /// 聚焦 [tabId]。
  Future<void> focusTab(String tabId);

  /// 创建标签为 [label] 的 workspace。
  Future<void> createWorkspace(String label);

  /// 关闭 [workspaceId]。
  Future<void> closeWorkspace(String workspaceId);

  /// 修改 [workspaceId] 的标签。
  Future<void> renameWorkspace(String workspaceId, String label);

  /// 聚焦 [workspaceId]。
  Future<void> focusWorkspace(String workspaceId);

  /// 向 [paneId] 粘贴多行文本（Q-06）。
  Future<void> pasteText(String paneId, String text);

  // inventory: PANE-WRITER-001
  /// 向 [paneId] 发送滚动操作（滚动发送模式专用）。
  ///
  /// [kind] 为 [ScrollSendKind.wheel] 时用 [WheelEncoder.encodeSgr]，为按键
  /// （PgUp/PgDn）时用 [WheelEncoder.encodePage] 编码，把 [ticks] 个
  /// 拼成 **1 条命令**发送（合并发送、最多 8 tick、D6）。
  ///
  /// 发送时 SGR / 转义序列按字面原样透传（tmux:
  /// `send-keys -l` / herdr: `send-text`）。在 SGR 原样透传未验证之前，
  /// [PaneCapabilities.wheelSend] 为 false，UI 会回退到 kind=key
  /// （D11）。失败时抛出实现的异常（`TmuxCommandException` /
  /// `HerdrCommandException`）。
  Future<void> sendScroll(
    String paneId, {
    required ScrollSendKind kind,
    required bool up,
    required int ticks,
  });

  /// 传输 [path] 指向的图片（Q-06）。
  Future<void> imageTransfer(String path);
}
