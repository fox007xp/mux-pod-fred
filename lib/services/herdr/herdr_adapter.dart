// inventory: HERDR-ADAPTER-000
/// 通过 SSH 执行 herdr CLI 的 adapter（公开门面）。
///
/// 组合按职责拆分的子组件，完整保留原有全部公开 API（isConnected + 读取 4 个 + 操作 17 个）
/// 进行委托。
/// - [HerdrCommandExecutor]：exec 基础层（read / mutation 共用，含错误分类）
/// - [HerdrReadClient]: read 操作（preflight / status / snapshot / paneRead）
/// - [HerdrMutationClient]：17 个 mutation 操作（执行走 executor，解析走
///   委托给 [HerdrMutationResult.parse]）
///
/// 保持为普通可继承类，方便测试通过覆写 `snapshot()` 注入数据
/// 支持替换缓存实例（供 herdr_snapshot_cache_test 与光标测试使用）。
library;

import '../../l10n/app_localizations.dart';
import '../backend/backend_adapter.dart';
import 'herdr_command_executor.dart';
import 'herdr_models.dart';
import 'herdr_mutation_client.dart';
import 'herdr_mutation_result.dart';
import 'herdr_read_client.dart';

/// 提供访问 herdr CLI 的 adapter（公开门面）。
///
/// 包装现有 [BackendAdapter]，采用优先调用 CLI 的方式获取 herdr JSON
/// 执行并解析命令。除读取侧（snapshot / pane read）外，
/// mutation 执行基础设施（[HerdrMutationResult]）与 mutation 方法集合
/// （sendText / sendKey / focusDirection / edges / resize / zoom / rename /
/// 提供 close / split / tab CRUD / workspace CRUD。mutation 均已公开，
/// （G6 修订约定 #3，Q-01：一次性放开全部 mutation 操作）。
///
/// 具体实现由职责拆分组件（[HerdrCommandExecutor] / [HerdrReadClient] /
/// 委托给 [HerdrMutationClient]）。公开 API 与签名与迁移前保持
/// 完全兼容（可继承的普通类）。
class HerdrAdapter {
  late final HerdrCommandExecutor _executor;
  late final HerdrReadClient _read;
  late final HerdrMutationClient _mutation;

  HerdrAdapter(
    BackendAdapter backend, {
    String? userExecutablePath,
    AppLocalizations? l10n,
  }) {
    _executor = HerdrCommandExecutor(
      backend,
      userExecutablePath: userExecutablePath,
      l10n: l10n,
    );
    _read = HerdrReadClient(_executor);
    _mutation = HerdrMutationClient(_executor);
  }

  /// 当前是否已连接（委托给 [HerdrCommandExecutor] 判断）。
  bool get isConnected => _executor.isConnected;

  // inventory: HERDR-ADAPTER-002
  /// preflight：执行 `herdr status --json` 校验 protocol（最低 17）。
  ///
  /// 委托给 [HerdrReadClient.preflight]（详见该实现）。
  /// 服务未运行时抛 [HerdrServerNotRunningException]，
  /// protocol 小于 17 时抛出 [HerdrProtocolMismatchException]。
  Future<HerdrStatus> preflight({Duration? timeout}) =>
      _read.preflight(timeout: timeout);

  // inventory: HERDR-ADAPTER-034
  /// 返回 `herdr status --json` 的原始结果（不做 protocol 校验）。
  ///
  /// 委托给 [HerdrReadClient.status]（详见该实现）。
  Future<HerdrStatus> status({Duration? timeout}) =>
      _read.status(timeout: timeout);

  // inventory: HERDR-ADAPTER-003
  /// 获取完整层级快照（workspace/tab/pane）。
  ///
  /// 委托给 [HerdrReadClient.snapshot]。测试中通过覆写此方法
  /// 通过 override 替换实现。
  Future<HerdrSnapshot> snapshot({Duration? timeout}) =>
      _read.snapshot(timeout: timeout);

  // inventory: HERDR-ADAPTER-004
  /// 读取 pane 内容。
  ///
  /// 委托给 [HerdrReadClient.paneRead]（详见该实现）。
  /// [viaPersistent] 表示通过持久 shell 执行（默认 false）。
  Future<HerdrPaneContent> paneRead(
    String paneId, {
    String source = 'recent',
    int? lines,
    bool ansi = false,
    bool viaPersistent = false,
    Duration? timeout,
  }) => _read.paneRead(
    paneId,
    source: source,
    lines: lines,
    ansi: ansi,
    viaPersistent: viaPersistent,
    timeout: timeout,
  );

  // ===== mutation（Q-02/Q-03/Q-06/Q-07，已公开）=====
  // 委托给 [HerdrMutationClient]（本类只保留发送路径选择逻辑。
  // 执行交给 executor，解析交给 [HerdrMutationResult.parse]）。

  // inventory: HERDR-ADAPTER-021
  /// 向 pane 发送文本（Q-06）。改为 fire-and-forget（Bug 2）。
  ///
  /// 委托给 [HerdrMutationClient.sendText]（详见该实现）。
  Future<HerdrMutationResult> sendText(
    String paneId,
    String text, {
    Duration? timeout,
  }) => _mutation.sendText(paneId, text, timeout: timeout);

  // inventory: HERDR-ADAPTER-022
  /// 向 pane 发送按键（Q-07）。与 [sendText] 一样改为 fire-and-forget。
  ///
  /// 委托给 [HerdrMutationClient.sendKey]（详见该实现）。
  Future<HerdrMutationResult> sendKey(
    String paneId,
    String keyName, {
    Duration? timeout,
  }) => _mutation.sendKey(paneId, keyName, timeout: timeout);

  // inventory: HERDR-ADAPTER-023
  /// 按方向切换焦点（带 `--pane` 参数）。无相邻项时返回 `changed:false` +
  /// `reason:"no_neighbor"` 的软性失败（[HerdrMutationResult.isNoNeighbor]）。
  ///
  /// 委托给 [HerdrMutationClient.focusDirection] 实现。
  Future<HerdrMutationResult> focusDirection(
    String paneId,
    String direction, {
    Duration? timeout,
  }) => _mutation.focusDirection(paneId, direction, timeout: timeout);

  // inventory: HERDR-ADAPTER-024
  /// 返回各方向是否存在可切换的相邻窗格（直接用于方向键提示）。
  ///
  /// 委托给 [HerdrMutationClient.edges] 实现。
  Future<HerdrMutationResult> edges(String paneId, {Duration? timeout}) =>
      _mutation.edges(paneId, timeout: timeout);

  // inventory: HERDR-ADAPTER-025
  /// 按比例调整窗格尺寸（Q-04）。超出合法范围返回 `changed:false` +
  /// `reason:"unchanged"`（[HerdrMutationResult.isUnchanged]）。
  ///
  /// 委托给 [HerdrMutationClient.resizePane] 实现。
  Future<HerdrMutationResult> resizePane(
    String paneId,
    String direction,
    double amount, {
    Duration? timeout,
  }) => _mutation.resizePane(paneId, direction, amount, timeout: timeout);

  // inventory: HERDR-ADAPTER-026
  /// zoom（Q-02）。[mode]: `'toggle'` / `'on'` / `'off'`（既定 `'toggle'`）。
  ///
  /// 委托给 [HerdrMutationClient.zoomPane] 实现。
  Future<HerdrMutationResult> zoomPane(
    String paneId, {
    String mode = 'toggle',
    Duration? timeout,
  }) => _mutation.zoomPane(paneId, mode: mode, timeout: timeout);

  // inventory: HERDR-ADAPTER-027
  /// 修改标签（Q-02）。委托给 [HerdrMutationClient.renamePane] 实现。
  Future<HerdrMutationResult> renamePane(
    String paneId,
    String label, {
    Duration? timeout,
  }) => _mutation.renamePane(paneId, label, timeout: timeout);

  // inventory: HERDR-ADAPTER-028
  /// 关闭 pane（**破坏性 close 的唯一入口**·Q-03）。
  ///
  /// 目标不存在返回 `pane_not_found` → [HerdrTargetNotFoundException]
  /// （用 `isHerdrTargetNotFound` 分类后进入重新解析流程）。实现见
  /// 委托给 [HerdrMutationClient.closePane]。
  Future<HerdrMutationResult> closePane(String paneId, {Duration? timeout}) =>
      _mutation.closePane(paneId, timeout: timeout);

  // inventory: HERDR-ADAPTER-029
  /// 分割 pane（Q-02）。响应不含 layout，因此需另行刷新反映
  /// 用 `snapshot()` 同步（T0 实测 6-a·H5 单一路径）。
  ///
  /// 委托给 [HerdrMutationClient.splitPane] 实现。
  Future<HerdrMutationResult> splitPane(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
    Duration? timeout,
  }) => _mutation.splitPane(
    paneId,
    direction,
    ratio: ratio,
    cwd: cwd,
    timeout: timeout,
  );

  // inventory: HERDR-ADAPTER-032
  /// 创建 tab（Q-05）。响应不含 layout（`result.tab`），因此
  /// 状态反映另行调用 `snapshot()` 同步（T18 单一路径）。
  ///
  /// 目标不存在返回 `workspace_not_found` → [HerdrTargetNotFoundException]。
  /// 委托给 [HerdrMutationClient.tabCreate] 实现。
  Future<HerdrMutationResult> tabCreate(
    String workspaceId, {
    String? label,
    String? cwd,
    bool? focus,
    Duration? timeout,
  }) => _mutation.tabCreate(
    workspaceId,
    label: label,
    cwd: cwd,
    focus: focus,
    timeout: timeout,
  );

  // inventory: HERDR-ADAPTER-033
  /// 关闭 tab（Q-05）。关闭 workspace 的最后一个 tab 时 workspace 也会
  /// 也会连带关闭。目标不存在时返回 `tab_not_found` →
  /// [HerdrTargetNotFoundException]。具体实现见 [HerdrMutationClient.tabClose]
  /// 进行委托。
  Future<HerdrMutationResult> tabClose(String tabId, {Duration? timeout}) =>
      _mutation.tabClose(tabId, timeout: timeout);

  // inventory: HERDR-ADAPTER-034
  /// 修改 tab 标签（Q-05）。实现见 [HerdrMutationClient.tabRename]
  /// 进行委托。
  Future<HerdrMutationResult> tabRename(
    String tabId,
    String label, {
    Duration? timeout,
  }) => _mutation.tabRename(tabId, label, timeout: timeout);

  // inventory: HERDR-ADAPTER-035
  /// 聚焦 tab（Q-05）。实现见 [HerdrMutationClient.tabFocus]
  /// 进行委托。
  Future<HerdrMutationResult> tabFocus(String tabId, {Duration? timeout}) =>
      _mutation.tabFocus(tabId, timeout: timeout);

  // inventory: HERDR-ADAPTER-036
  /// 创建 workspace（Q-05）。创建 workspace 的同时会创建首个 tab 和 root
  /// 同时还会创建 pane。响应不含 layout（`result.workspace`），因此
  /// 状态反映另行调用 `snapshot()` 同步（T18 单一路径）。
  ///
  /// 委托给 [HerdrMutationClient.workspaceCreate] 实现。
  Future<HerdrMutationResult> workspaceCreate({
    String? label,
    String? cwd,
    bool? focus,
    Duration? timeout,
  }) => _mutation.workspaceCreate(
    label: label,
    cwd: cwd,
    focus: focus,
    timeout: timeout,
  );

  // inventory: HERDR-ADAPTER-037
  /// 关闭 workspace（Q-05）。目标不存在返回 `workspace_not_found` →
  /// [HerdrTargetNotFoundException]。具体实现见
  /// 委托给 [HerdrMutationClient.workspaceClose]。
  Future<HerdrMutationResult> workspaceClose(
    String workspaceId, {
    Duration? timeout,
  }) => _mutation.workspaceClose(workspaceId, timeout: timeout);

  // inventory: HERDR-ADAPTER-038
  /// 修改 workspace 标签（Q-05）。实现见
  /// 委托给 [HerdrMutationClient.workspaceRename]。
  Future<HerdrMutationResult> workspaceRename(
    String workspaceId,
    String label, {
    Duration? timeout,
  }) => _mutation.workspaceRename(workspaceId, label, timeout: timeout);

  // inventory: HERDR-ADAPTER-039
  /// 聚焦 workspace（Q-05）。实现见
  /// 委托给 [HerdrMutationClient.workspaceFocus]。
  Future<HerdrMutationResult> workspaceFocus(
    String workspaceId, {
    Duration? timeout,
  }) => _mutation.workspaceFocus(workspaceId, timeout: timeout);
}
