// inventory: HERDR-EXEC-000
/// herdr CLI 的 exec 执行基座（read 与 mutation 共用）。
///
/// 通过 [BackendAdapter] 执行 herdr CLI，并将错误分类包装为 target-not-found /
/// command 执行失败 / SSH 断连异常。[HerdrReadClient]（读）与
/// [HerdrMutationClient]（写）都委托给这个执行基座。
/// 本地化文案通过 [HerdrCommandExecutor.strings] 延迟解析
/// （`_l10n ?? lookupL10n()`，语言切换后能立即使用最新语言）。
library;

import 'dart:async';
import 'dart:convert';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_lookup.dart';
import '../backend/backend_adapter.dart';
import '../command/command_request.dart';
import '../command/command_result.dart';
import '../connection_error.dart';
import 'herdr_commands.dart';
import 'herdr_errors.dart';

/// 提供 herdr CLI 访问能力的 exec 执行基座（读与写共用）。
///
/// 发送前在 [_resolve] 中应用用户指定的 userExecutablePath；失败包装为
/// [HerdrTargetNotFoundException] / [HerdrCommandException] /
/// [SshConnectionError] 抛出。
class HerdrCommandExecutor {
  final BackendAdapter _backend;
  final String? _userExecutablePath;

  /// 可选的本地化文案对象。为 null 时回退英文（兼容现有测试）。
  final AppLocalizations? _l10n;

  /// 已解析的本地化文案。未指定时从设置语言缓存动态解析。
  AppLocalizations get _strings => _l10n ?? lookupL10n();

  /// 读写两侧构造异常消息所使用的本地化文案。
  ///
  /// 对外公开的 [_strings]（延迟解析属性），每次读取返回当前最新语言文案。
  AppLocalizations get strings => _strings;

  HerdrCommandExecutor(
    this._backend, {
    String? userExecutablePath,
    AppLocalizations? l10n,
  }) : _userExecutablePath = userExecutablePath ?? _backend.userExecutablePath,
       _l10n = l10n;

  /// 当前是否处于已连接状态。
  bool get isConnected => _backend.isConnected;

  /// 将命令以 fire-and-forget 方式发送到输入专用持久 shell。
  ///
  /// 若输入 shell 不存在、尚未启动或发送失败（[BackendTransportException] 或 shell 断开），
  /// 返回 false。发送失败时通过 [_backend.restartInputTransport] 尝试恢复（与 tmux
  /// 的 `sendKeysCommand` 策略一致）。成功（true）时调用方不再回退 exec。
  /// 成功（返回 true）时，调用方不再回退走 exec。
  bool trySendNoWait(String command) {
    final input = _backend.inputTransport;
    if (input == null || !input.isStarted) return false;
    try {
      input.sendNoWait(_resolve(command));
      return true;
    } on BackendTransportException {
      unawaited(_backend.restartInputTransport());
      return false;
    }
  }

  /// 执行 mutation 命令，成功时返回响应的 stdout。
  ///
  /// - **成功判定只看 rc 和 stderr**。即使 stdout 为空（send-text / send-keys /
  /// rename / close / split 等），只要 rc=0 就视为成功（R7）。
  /// stdout 非空时从响应 JSON 中提取 `changed` / `reason` / `layout`
  /// （由 [HerdrMutationResult.parse] 负责解析）。
  /// - 失败时与 [execChecked] 采用相同分类：
  ///   - target-not-found → [HerdrTargetNotFoundException]
  /// - `invalid_key` → 带 errorCode 的 [HerdrCommandException]
  /// （通过 [isHerdrInvalidKey] 判断，属防御性处理）
  /// - 其它错误 → [HerdrCommandException]
  /// - exitCode 为 null 且输出为空属于 SSH/传输层异常，抛
  /// [SshConnectionError]（会被 `isServerDownException` 归类为 server-down）。
  Future<String> execMutation(String command, {Duration? timeout}) async {
    final resolved = _resolve(command);
    final result = await _backend.execute(
      CommandRequest(
        command: resolved,
        transport: CommandTransportPreference.ephemeralOnly,
        output: CommandOutputRequirement.separatedOutput,
        timeout: timeout,
      ),
    );
    final stderr = result.stderr.trim();
    final exitCode = result.exitCode;

    if (exitCode == null && result.stdout.trim().isEmpty && stderr.isEmpty) {
      throw SshConnectionError(_strings.connHerdrChannelClosed(resolved));
    }

    if ((exitCode != null && exitCode != 0) || stderr.isNotEmpty) {
      final errorCode = _extractErrorCodeFrom(result);
      final kind = herdrTargetNotFoundKindForCode(errorCode);
      if (kind != null) {
        throw HerdrTargetNotFoundException(
          kind: kind,
          message: _buildErrorMessageFrom(result),
          errorCode: errorCode,
          exitCode: exitCode,
        );
      }
      throw HerdrCommandException(
        _buildErrorMessageFrom(result),
        exitCode: exitCode,
        errorCode: errorCode,
      );
    }
    return result.stdout;
  }

  /// 通过 [CommandExecutor.execute] 执行命令，将非 0 退出码或错误输出转为异常（读路径）。
  /// 转为异常抛出（用于 read 路径）。
  ///
  /// target-not-found 系 errorCode（`pane_not_found` / `tab_not_found` /
  /// 若错误属于目标不存在（如 `workspace_not_found`）则抛 [HerdrTargetNotFoundException]，
  /// 其它失败抛 [HerdrCommandException]。
  ///
  /// **exitCode 为 null 且输出为空**的结果并非「herdr 命令执行失败」，
  /// 而是 SSH/传输层异常（通道未返回退出码和输出就关闭、连接断开等），
  /// 因此抛 [SshConnectionError]。它会被 [isServerDownException] 归为 server-down，
  /// 进入调用方的自动重连/通知流程，避免旧逻辑把「exitCode null → HerdrCommandException
  /// → 误判为无 herdr pane」静默吞掉（TERM-HERDR 诊断改进）。
  /// （接上句）。
  ///
  /// 若 exitCode 为 null 但输出非空，视为「已拿到输出但退出码缺失」，照常返回输出
  /// （由后续解析器验证其有效性）。
  ///
  /// [viaPersistent] 为 true 时通过持久 shell 执行（复用通道 + 避开 exec 锁，修复 bug2）。
  /// 持久 shell 返回的是合并流（PTY），错误分类依靠退出码和从
  /// [CommandResult.primaryOutput] 提取 errorCode 来保持（target-not-found / server-down）；
  /// 临时 exec 路径则使用分离流（stdout/stderr 分开）做错误分类。
  /// （接上句）。
  Future<String> execChecked(
    String command, {
    Duration? timeout,
    bool viaPersistent = false,
  }) async {
    final resolved = _resolve(command);
    final result = await _backend.execute(
      CommandRequest(
        command: resolved,
        transport: viaPersistent
            ? CommandTransportPreference.persistentPreferred
            : CommandTransportPreference.ephemeralOnly,
        output: viaPersistent
            ? CommandOutputRequirement.exitCode
            : CommandOutputRequirement.separatedOutput,
        timeout: timeout,
      ),
    );
    final stderr = result.stderr.trim();
    final exitCode = result.exitCode;
    final primary = result.primaryOutput;

    if (exitCode == null && primary.trim().isEmpty && stderr.isEmpty) {
      throw SshConnectionError(_strings.connHerdrChannelClosed(resolved));
    }

    if ((exitCode != null && exitCode != 0) || stderr.isNotEmpty) {
      final errorCode = _extractErrorCodeFrom(result);
      final kind = herdrTargetNotFoundKindForCode(errorCode);
      if (kind != null) {
        throw HerdrTargetNotFoundException(
          kind: kind,
          message: _buildErrorMessageFrom(result),
          errorCode: errorCode,
          exitCode: exitCode,
        );
      }
      throw HerdrCommandException(
        _buildErrorMessageFrom(result),
        exitCode: exitCode,
        errorCode: errorCode,
      );
    }
    return primary;
  }

  /// 将 [command] 开头的 `herdr` 替换为用户指定的可执行文件路径。
  String _resolve(String command) {
    final path = _userExecutablePath?.trim();
    if (path == null || path.isEmpty) return command;
    return command.replaceFirst(RegExp(r'^herdr\b'), path);
  }

  /// 根据 [CommandResult] 组装错误消息。
  ///
  /// 在合并流（merged）路径中 stderr 混入 primaryOutput，因此不仅检查 stderr，
  /// 也检查 primaryOutput（针对 bug2 的根本修复）。
  String _buildErrorMessageFrom(CommandResult result) {
    final stderr = result.stderr.trim();
    if (stderr.isNotEmpty) {
      return _strings.connHerdrCommandFailed(stderr);
    }
    final errorCode = _extractErrorCodeFrom(result);
    if (errorCode != null) {
      // 错误码来自服务端（机器可读格式），不做本地化，仅对前缀部分使用 l10n 键。
      // 为与原字符串格式完全兼容，exitCode 连同 null 一起转成字符串传入。
      // 为保持与原字面量完全兼容，exitCode 连同 null 一起转成字符串传入。
      return _strings.connHerdrCommandFailedErrorCode(
        errorCode,
        '${result.exitCode}',
      );
    }
    // 诊断信息：附上输出是否为空及字节数（用于区分「命令有输出但退出码异常/缺失」）。
    // 遵循 A8 隐私规则，不记录输出具体内容（如快照 JSON），只记录字节数。
    // 隐私规则，不记录输出具体内容（如 snapshot JSON），只记录字节数。
    final primary = result.primaryOutput.trim();
    if (primary.isEmpty) {
      return _strings.connHerdrCommandFailedExitCode('${result.exitCode}');
    }
    return _strings.connHerdrCommandFailedExitCodePreview(
      '${result.exitCode}',
      primary.length,
    );
  }

  /// 在 stdout 和 stderr 中查找结构化错误 JSON 的 `error.code`（找不到返回 null）。
  /// （找不到返回 null）。
  ///
  /// 输出格式（G4 实测）:
  /// `{"error":{"code":"workspace_not_found","message":"..."},"id":"cli:pane:get"}`
  /// 部分 CLI 实现会把错误写到 stderr，因此两者都要检查。合并流路径下错误 JSON
  /// 混在 primaryOutput 里，所以 primaryOutput 也要检查（针对 bug2 修复）。
  /// 进行检查（针对 bug2 的根本修复）。
  String? _extractErrorCodeFrom(CommandResult result) {
    final candidates = <String>[
      result.stdout,
      result.stderr,
      result.primaryOutput,
    ];
    for (final text in candidates) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          final error = decoded['error'];
          if (error is Map<String, dynamic>) {
            final code = error['code'];
            if (code is String && code.isNotEmpty) return code;
          }
        }
      } catch (_) {
        // 不是合法 JSON 时忽略
      }
    }
    return null;
  }
}
