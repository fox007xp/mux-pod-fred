// inventory: HERDR-READ-000
/// 提供读操作（preflight / status / snapshot / paneRead）。
///
/// 命令执行委托给 [HerdrCommandExecutor.execChecked]，stdout 的校验与解析委托给
/// [HerdrStatusParser] / [HerdrSnapshotParser] / [HerdrPaneContentParser] /
/// [HerdrPreflight] 等解析器。
library;

import 'herdr_command_executor.dart';
import 'herdr_commands.dart';
import 'herdr_models.dart';
import 'herdr_parser.dart';

/// 提供读操作（preflight / status / snapshot / paneRead）的客户端。
///
/// 将执行委托给 exec 基座（[HerdrCommandExecutor]），并用解析器校验 stdout。
/// 本地化文案使用 executor 的延迟解析（[HerdrCommandExecutor.strings]）。
/// （使用 [HerdrCommandExecutor.strings]）。
class HerdrReadClient {
  final HerdrCommandExecutor _exec;

  HerdrReadClient(this._exec);

  // inventory: HERDR-ADAPTER-002
  /// preflight：执行 `herdr status --json` 并校验 protocol 版本（最低 17）。
  ///
  /// 服务端未运行时抛 [HerdrServerNotRunningException]，
  /// protocol 低于 17 时抛 [HerdrProtocolMismatchException]。
  Future<HerdrStatus> preflight({Duration? timeout}) async {
    final stdout = await _exec.execChecked(
      HerdrCommands.preflightCommand(),
      timeout: timeout,
    );
    final HerdrStatus status;
    try {
      status = HerdrStatusParser.parse(stdout);
    } on FormatException catch (e) {
      throw HerdrCommandException(
        _exec.strings.connHerdrParseStatusFailed(e.message),
      );
    }
    return HerdrPreflight.validate(status, l10n: _exec.strings);
  }

  // inventory: HERDR-ADAPTER-034
  /// 返回 `herdr status --json` 的原始结果（不做 protocol 版本校验）。
  ///
  /// [preflight] 会校验客户端与服务端兼容的最低 protocol 及服务运行状态。
  /// caret helper 使用自己专用的 protocol 支持列表判断服务端版本，
  /// 因此通过本方法获取未经校验的 [HerdrStatus]。
  /// protocol 判定与 socket 路径推导由调用方负责。
  Future<HerdrStatus> status({Duration? timeout}) async {
    final stdout = await _exec.execChecked(
      HerdrCommands.preflightCommand(),
      timeout: timeout,
    );
    try {
      return HerdrStatusParser.parse(stdout);
    } on FormatException catch (e) {
      throw HerdrCommandException(
        _exec.strings.connHerdrParseStatusFailed(e.message),
      );
    }
  }

  // inventory: HERDR-ADAPTER-003
  /// 获取完整层级快照（workspace / tab / pane）。
  Future<HerdrSnapshot> snapshot({Duration? timeout}) async {
    final stdout = await _exec.execChecked(
      HerdrCommands.snapshot(),
      timeout: timeout,
    );
    try {
      return HerdrSnapshotParser.parse(stdout);
    } on FormatException catch (e) {
      throw HerdrCommandException(
        _exec.strings.connHerdrParseSnapshotFailed(e.message),
      );
    }
  }

  // inventory: HERDR-ADAPTER-004
  /// 读取窗格内容。
  ///
  /// [source]：`'visible'`（仅可见区域）或 `'recent'`（含近期历史）。
  /// [lines]：读取行数（null 表示读取全部）。
  /// [ansi]：为 true 时加 `--raw` 获取包含 ANSI 转义的原始输出。
  /// [viaPersistent]：为 true 时通过持久 shell（[execPersistentWithExitCode]）
  /// 执行，避免频繁开关通道及 exec 锁串行等待（bug2 修复：解决绘制卡顿，
  /// 与 tmux 经 `execPersistent` 轮询对称）。默认 false（沿用 `execWithExitCode`），
  /// 深历史等低频、大输出量的读取仍走独立 exec 通道（与 tmux 的 `capturePane` 一致）。
  /// （接上句）。
  Future<HerdrPaneContent> paneRead(
    String paneId, {
    String source = 'recent',
    int? lines,
    bool ansi = false,
    bool viaPersistent = false,
    Duration? timeout,
  }) async {
    final stdout = await _exec.execChecked(
      HerdrCommands.paneRead(paneId, source: source, lines: lines, ansi: ansi),
      timeout: timeout,
      viaPersistent: viaPersistent,
    );
    return HerdrPaneContentParser.parse(stdout, ansi: ansi);
  }
}
