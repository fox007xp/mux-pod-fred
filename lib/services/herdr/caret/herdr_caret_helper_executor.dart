// inventory: HERDR-CARET-EXEC-000
/// 负责单次执行已部署的 herdr-caret-helper（获取快照）。
///
/// 处理流程（Phase 3 契约，执行部分）：
/// 用 shellQuote 后的参数拼装命令 → 通过临时 SSH 执行 → 校验输出
///（单行 JSON、64KB 截断、退出码）。每次调用都实际执行一次 helper，
/// 执行频率控制（TTL、按窗格 single-flight、epoch 比对）由上层
/// reader（[HerdrCaretHelperSnapshotReader]）负责，因此这里不做 single-flight。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'herdr_caret_helper_manifest.dart';
import 'herdr_caret_helper_types.dart';
import 'herdr_caret_shell_args.dart';
import 'herdr_caret_ssh.dart';

/// helper 子命令白名单（herdr OSC 8 超链接实验功能）。
/// caret（原有功能）省略子命令（在 [HerdrCaretHelperExecutor.runHelper] 中
/// 传 `subcommand: null`），因此不包含在此枚举中。
enum HerdrCaretHelperSubcommand {
  hyperlinks,
  scrollbackLinks;

  /// CLI 上的子命令字符串。
  String get cliName => switch (this) {
    HerdrCaretHelperSubcommand.hyperlinks => 'hyperlinks',
    HerdrCaretHelperSubcommand.scrollbackLinks => 'scrollback-links',
  };
}

/// 传给 [HerdrCaretHelperExecutor.runHelper] 的 `preTimeoutArgs` /
/// `postTimeoutArgs` 的单个附加标志参数（标志名与原始值）。
/// 值由执行器用 [HerdrCaretShellArgs.shellQuote] 加引号
///（调用方不得传入已加引号的字符串）。
typedef HerdrCaretHelperExtraArg = (String flag, String value);

/// 负责执行已部署 helper 的执行器。
class HerdrCaretHelperExecutor {
  /// helper stdout 的最大长度（超出部分截断）。
  static const int maxStdoutBytes = 64 * 1024;

  /// 附加标志名的格式（`--` + 小写字母开头 + 小写字母数字或连字符）。
  static final RegExp _flagPattern = RegExp(r'^--[a-z][a-z0-9-]*$');

  final HerdrCaretSshRunner _sshRunner;
  final HerdrCaretHelperManifest _manifest;

  HerdrCaretHelperExecutor({
    required HerdrCaretSshRunner sshRunner,
    required HerdrCaretHelperManifest manifest,
  }) : _sshRunner = sshRunner,
       _manifest = manifest;

  /// 执行一次 helper。
  ///
  /// 本层不对执行做 single-flight（每次调用都实际执行）。原因：
  /// - single-flight 的作用域是「同一 connection / pane / epoch」，若按 connection
  ///   合并，不同 pane 的请求会混在一起，返回 paneId 不匹配的 stdout
  ///  （最终只会在 reader 侧被判过期丢弃，白白浪费）。
  /// - 频率控制（TTL、按 pane single-flight、epoch 比对、切 pane 时丢弃过期结果）
  ///   属于 [HerdrCaretHelperSnapshotReader] 的职责层；若 manager 按 connection
  ///   合并执行，会与 reader 的契约重复甚至互相干扰。
  /// - manager 的 memoize 只针对安装（install）动作。
  ///
  /// [subcommand] 为 null 时命令形态与原有 caret 调用（省略子命令）一致
  ///（herdr OSC 8 超链接实验功能的兼容要求）；`hyperlinks`/`scrollback-links` 传入非 null 值。
  /// 参数接收的是 [HerdrCaretHelperSubcommand] 白名单枚举而非裸字符串。
  ///
  /// 参数按 caret、hyperlinks、scrollback-links 三种命令形式以以下顺序拼装：
  /// ```
  /// remotePath [subcommand] [--api-socket apiSocket] --socket clientSocket
  ///   --pane paneId --protocol protocol --cols cols [--rows rows]
  ///   [preTimeoutArgs...] --timeout-ms (helperTimeout ?? timeout)
  ///   [postTimeoutArgs...]
  /// ```
  ///
  /// - [apiSocket] 为 null 时不输出 `--api-socket`（caret 恒为 null，
  ///   hyperlinks/scrollback-links 恒传非 null）。加 `--api-socket` 后 helper 的行为
  ///   按协议/子命令不同：hyperlinks（全部协议）及 scrollback-links 在 protocol 22 下
  ///   是 fail-open（读不到就静默回退到 `--cols`/`--rows`）；scrollback-links 在
  ///   protocol 17/20 下是 fail-closed（读不到就以 `winsize_unavailable` 中止，
  ///   不回退，见 [HerdrHelperErrorKind.winsizeUnavailable]）。
  /// - [rows] 为 null 时不输出 `--rows`（scrollback-links 只传窗格宽度）。
  /// - [helperTimeout] 为 null 时取 [timeout]（即 SSH 执行超时时间），
  ///   与既有 caret 调用路径保持一致。
  /// - [preTimeoutArgs] / [postTimeoutArgs] 是 `(flag, value)` 对
  ///   （[HerdrCaretHelperExtraArg]）列表（如 `('--window', '120')`）。
  ///   调用方不得传入已加引号的字符串；执行器会先按白名单正则（`^--[a-z][a-z0-9-]*$`）
  ///   校验标志名，再用 [HerdrCaretShellArgs.shellQuote] 给值加引号后拼接
  ///  （不把加引号交给调用方做。同一标志可传多次，例如 `--window` 最多传 3 次）。
  Future<String> runHelper(
    HerdrCaretInstallation installation, {
    HerdrCaretHelperSubcommand? subcommand,
    String? apiSocket,
    required String clientSocket,
    required String paneId,
    required int cols,
    int? rows,
    List<HerdrCaretHelperExtraArg> preTimeoutArgs = const [],
    required int protocol,
    required Duration timeout,
    Duration? helperTimeout,
    List<HerdrCaretHelperExtraArg> postTimeoutArgs = const [],
  }) {
    return _doRunHelper(
      installation,
      subcommand: subcommand,
      apiSocket: apiSocket,
      clientSocket: clientSocket,
      paneId: paneId,
      cols: cols,
      rows: rows,
      preTimeoutArgs: preTimeoutArgs,
      protocol: protocol,
      timeout: timeout,
      helperTimeout: helperTimeout,
      postTimeoutArgs: postTimeoutArgs,
    );
  }

  Future<String> _doRunHelper(
    HerdrCaretInstallation installation, {
    HerdrCaretHelperSubcommand? subcommand,
    String? apiSocket,
    required String clientSocket,
    required String paneId,
    required int cols,
    int? rows,
    List<HerdrCaretHelperExtraArg> preTimeoutArgs = const [],
    required int protocol,
    required Duration timeout,
    Duration? helperTimeout,
    List<HerdrCaretHelperExtraArg> postTimeoutArgs = const [],
  }) async {
    final buffer = StringBuffer(
      HerdrCaretShellArgs.shellQuote(installation.remotePath),
    );
    if (subcommand != null) buffer.write(' ${subcommand.cliName}');
    if (apiSocket != null) {
      buffer.write(
        ' --api-socket ${HerdrCaretShellArgs.shellQuote(apiSocket)}',
      );
    }
    buffer.write(' --socket ${HerdrCaretShellArgs.shellQuote(clientSocket)}');
    buffer.write(' --pane ${HerdrCaretShellArgs.shellQuote(paneId)}');
    buffer.write(' --protocol $protocol');
    buffer.write(' --cols $cols');
    if (rows != null) buffer.write(' --rows $rows');
    for (final arg in preTimeoutArgs) {
      _writeExtraArg(buffer, arg);
    }
    buffer.write(' --timeout-ms ${(helperTimeout ?? timeout).inMilliseconds}');
    for (final arg in postTimeoutArgs) {
      _writeExtraArg(buffer, arg);
    }
    final command = buffer.toString();
    final result = await _sshRunner.exec(command, timeout: timeout);

    if (result.exitCode != null && result.exitCode != 0) {
      _fail(
        HerdrCaretHelperFailure.execFailed,
        'Helper exited with ${result.exitCode}',
        null,
        _extractHelperErrorKind(result.stderr),
      );
    }

    var stdout = result.stdout.trim();
    if (stdout.length > maxStdoutBytes) {
      stdout = stdout.substring(0, maxStdoutBytes);
      _log('${_manifest.helperName}: stdout truncated');
    }
    if (stdout.isEmpty && result.exitCode == null) {
      _fail(HerdrCaretHelperFailure.connectFailed, 'Helper produced no output');
    }
    if (!stdout.startsWith('{') || !stdout.endsWith('}')) {
      _fail(
        HerdrCaretHelperFailure.invalidOutput,
        'Helper output is not a single JSON line',
      );
    }
    return stdout;
  }

  /// 输出一个附加参数（[preTimeoutArgs] / [postTimeoutArgs] 中的一项）。
  ///
  /// 标志名按白名单（[_flagPattern]）校验，值用 [HerdrCaretShellArgs.shellQuote]
  /// 加引号（废除由调用方传入已加引号字符串的旧约定）。
  void _writeExtraArg(StringBuffer buffer, HerdrCaretHelperExtraArg arg) {
    final (flag, value) = arg;
    if (!_flagPattern.hasMatch(flag)) {
      _fail(HerdrCaretHelperFailure.invalidOutput, 'Invalid flag name: $flag');
    }
    buffer.write(' $flag ${HerdrCaretShellArgs.shellQuote(value)}');
  }

  Never _fail(
    HerdrCaretHelperFailure failure,
    String message, [
    Object? cause,
    HerdrHelperErrorKind? helperErrorKind,
  ]) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] ${failure.name}: $message');
    }
    throw HerdrCaretHelperException(failure, message, cause, helperErrorKind);
  }

  /// 从 helper 的 stderr 中提取 [HerdrHelperErrorKind]。
  ///
  /// 仅当 stderr trim 后不超过 256 字节，且是 `{"error":"<kind>"}` 这种
  /// **不含其它键**的 JSON 对象，并且 `<kind>` 在已知白名单内时返回非 null。
  /// 其余情况（非 JSON、过长、未知 kind、多余键）一律返回 null（stderr 原文
  /// 在此也不传给异常或日志，与 main.rs:11 的策略一致）。
  HerdrHelperErrorKind? _extractHelperErrorKind(String stderr) {
    final trimmed = stderr.trim();
    if (trimmed.isEmpty || utf8.encode(trimmed).length > 256) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded.length != 1 || !decoded.containsKey('error')) return null;
    final kind = decoded['error'];
    if (kind is! String) return null;
    return HerdrHelperErrorKind.fromWireName(kind);
  }

  void _log(String message) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] $message');
    }
  }
}
