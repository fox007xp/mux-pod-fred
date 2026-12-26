// inventory: HERDR-MUT-000
/// 提供 17 个 mutation 操作（sendText / sendKey / focusDirection /
/// edges / resize / zoom / rename / close / split / tab CRUD /
/// workspace CRUD）。
///
/// 本客户端只负责**选择发送路径**（[HerdrCommandExecutor.trySendNoWait]
/// 成功 → 裸结果 / 失败 → 委托 executor）。
/// 执行（组装 CommandRequest、异常分类）委托给 [HerdrCommandExecutor.execMutation]，
/// 结果解析委托给 [HerdrMutationResult.parse]。
library;

import 'herdr_command_executor.dart';
import 'herdr_commands.dart';
import 'herdr_mutation_result.dart';

/// mutation 操作的客户端。
///
/// 把执行和解析委托给 executor / [HerdrMutationResult.parse]，
/// 只在 fire-and-forget 发送（[HerdrCommandExecutor.trySendNoWait]）成功时
/// 才保持返回裸成功结果的分支。
class HerdrMutationClient {
  final HerdrCommandExecutor _exec;

  HerdrMutationClient(this._exec);

  // inventory: HERDR-ADAPTER-021
  /// 向 pane 发送文本（Q-06）。
  ///
  /// 改为 fire-and-forget（bug2：修复绘制延迟）：输入专用的持久 shell
  /// （[BackendAdapter.inputTransport]）可用时用 [sendNoWait] 立即发送，
  /// 避开 exec 锁串行化和通道开关（与 tmux 的 `sendKeysNoWait` →
  /// `inputTransport.sendNoWait` 对称）。
  /// 没有输入 shell 或发送失败时，
  /// 仍按原方式回退到 [HerdrCommandExecutor.execMutation]
  /// （exec 通道、等待响应）。
  Future<HerdrMutationResult> sendText(
    String paneId,
    String text, {
    Duration? timeout,
  }) {
    final command = HerdrCommands.paneSendText(paneId, text);
    if (_exec.trySendNoWait(command)) {
      return Future.value(const HerdrMutationResult());
    }
    return _exec
        .execMutation(command, timeout: timeout)
        .then(HerdrMutationResult.parse);
  }

  // inventory: HERDR-ADAPTER-022
  /// 向 pane 发送按键（Q-07）。
  ///
  /// [keyName] 假定是已用 `PaneKeyMap.mapSpecialKey` 转换好的 herdr 键名
  /// （被接受的键直接发送，被拒绝的键走 `send-text` 路径时用 [sendText]）。
  /// 与 [sendText] 一样改为 fire-and-forget（有输入 shell 时用 [sendNoWait]）。
  Future<HerdrMutationResult> sendKey(
    String paneId,
    String keyName, {
    Duration? timeout,
  }) {
    final command = HerdrCommands.paneSendKeys(paneId, keyName);
    if (_exec.trySendNoWait(command)) {
      return Future.value(const HerdrMutationResult());
    }
    return _exec
        .execMutation(command, timeout: timeout)
        .then(HerdrMutationResult.parse);
  }

  // inventory: HERDR-ADAPTER-023
  /// 按方向 focus（指定 `--pane`）。
  ///
  /// 没有相邻 pane 时是 `changed:false` + `reason:"no_neighbor"` 的软失败
  /// （[HerdrMutationResult.isNoNeighbor]）。用响应里的 layout 同步。
  Future<HerdrMutationResult> focusDirection(
    String paneId,
    String direction, {
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.paneFocus(paneId, direction),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-024
  /// 返回是否存在相邻方向（直接决定 navigableDirections 的显示）。
  Future<HerdrMutationResult> edges(String paneId, {Duration? timeout}) => _exec
      .execMutation(HerdrCommands.paneEdges(paneId), timeout: timeout)
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-025
  /// 相对比例 resize（Q-04）。
  ///
  /// [amount] 是在当前 ratio 上累加，并 clamp 到 [0.1, 0.9]。超出分割边界时
  /// `changed:false` + `reason:"unchanged"`（[HerdrMutationResult.isUnchanged]）。
  Future<HerdrMutationResult> resizePane(
    String paneId,
    String direction,
    double amount, {
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.paneResize(paneId, direction, amount),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-026
  /// zoom（Q-02）。
  ///
  /// [mode]：`'toggle'` / `'on'` / `'off'`（默认 `'toggle'`）。
  Future<HerdrMutationResult> zoomPane(
    String paneId, {
    String mode = 'toggle',
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.paneZoom(paneId, mode: mode),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-027
  /// 修改标签（Q-02）。
  Future<HerdrMutationResult> renamePane(
    String paneId,
    String label, {
    Duration? timeout,
  }) => _exec
      .execMutation(HerdrCommands.paneRename(paneId, label), timeout: timeout)
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-028
  /// 关闭 pane（**破坏性 close 的唯一路径**，Q-03）。
  ///
  /// 目标不存在时返回 `pane_not_found` → [HerdrTargetNotFoundException]
  /// （用 `isHerdrTargetNotFound` 分类，再去重新解析）。
  Future<HerdrMutationResult> closePane(String paneId, {Duration? timeout}) =>
      _exec
          .execMutation(HerdrCommands.paneClose(paneId), timeout: timeout)
          .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-029
  /// 分割 pane（Q-02）。
  ///
  /// 响应里不含 layout，所以另行用 `snapshot()` 同步
  /// （T0 实测 6-a、H5 单一路径）。
  Future<HerdrMutationResult> splitPane(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.paneSplit(paneId, direction, ratio: ratio, cwd: cwd),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-032
  /// 创建 tab（Q-05）。
  ///
  /// [workspaceId]：创建目标的 workspace ID（例如 "w1"）。
  /// [label]：显示标签（可省略）。
  /// [cwd]：root pane 的起始目录（可省略）。
  /// [focus]：null 时省略（herdr 默认：焦点不变），true 时 `--focus`，
  /// false 时 `--no-focus`。
  /// 响应里不含 layout（`result.tab`），所以另行用 `snapshot()`
  /// 同步（T18 单一路径）。目标不存在时 `workspace_not_found` →
  /// [HerdrTargetNotFoundException]。
  Future<HerdrMutationResult> tabCreate(
    String workspaceId, {
    String? label,
    String? cwd,
    bool? focus,
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.tabCreate(
          workspaceId,
          label: label,
          cwd: cwd,
          focus: focus,
        ),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-033
  /// 关闭 tab（Q-05）。
  ///
  /// 关闭 workspace 的最后一个 tab 时，workspace 也会连锁结束。
  /// 目标不存在时 `tab_not_found` → [HerdrTargetNotFoundException]。
  Future<HerdrMutationResult> tabClose(String tabId, {Duration? timeout}) =>
      _exec
          .execMutation(HerdrCommands.tabClose(tabId), timeout: timeout)
          .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-034
  /// 修改 tab 的标签（Q-05）。
  Future<HerdrMutationResult> tabRename(
    String tabId,
    String label, {
    Duration? timeout,
  }) => _exec
      .execMutation(HerdrCommands.tabRename(tabId, label), timeout: timeout)
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-035
  /// 聚焦到 tab（Q-05）。
  Future<HerdrMutationResult> tabFocus(String tabId, {Duration? timeout}) =>
      _exec
          .execMutation(HerdrCommands.tabFocus(tabId), timeout: timeout)
          .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-036
  /// 创建 workspace（Q-05）。
  ///
  /// 创建 workspace 的同时也会创建第一个 tab 和 root pane。响应里不含 layout
  /// （`result.workspace`），所以另行用 `snapshot()` 同步
  /// （T18 单一路径）。
  /// [label]：显示标签（可省略）。[cwd]：root pane 的起始目录。
  /// [focus]：null 时省略（herdr 默认：焦点不变），true 时 `--focus`，
  /// false 时 `--no-focus`。
  Future<HerdrMutationResult> workspaceCreate({
    String? label,
    String? cwd,
    bool? focus,
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.workspaceCreate(label: label, cwd: cwd, focus: focus),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-037
  /// 关闭 workspace（Q-05）。
  ///
  /// 目标不存在时 `workspace_not_found` → [HerdrTargetNotFoundException]。
  Future<HerdrMutationResult> workspaceClose(
    String workspaceId, {
    Duration? timeout,
  }) => _exec
      .execMutation(HerdrCommands.workspaceClose(workspaceId), timeout: timeout)
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-038
  /// 修改 workspace 的标签（Q-05）。
  Future<HerdrMutationResult> workspaceRename(
    String workspaceId,
    String label, {
    Duration? timeout,
  }) => _exec
      .execMutation(
        HerdrCommands.workspaceRename(workspaceId, label),
        timeout: timeout,
      )
      .then(HerdrMutationResult.parse);

  // inventory: HERDR-ADAPTER-039
  /// 聚焦到 workspace（Q-05）。
  Future<HerdrMutationResult> workspaceFocus(
    String workspaceId, {
    Duration? timeout,
  }) => _exec
      .execMutation(HerdrCommands.workspaceFocus(workspaceId), timeout: timeout)
      .then(HerdrMutationResult.parse);
}
