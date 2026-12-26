// inventory: HERDR-CARET-SSH-000
/// ephemeral SSH 执行的基础。
///
/// 包装 [SshClient.execute]，把执行层的失败（断开、超时）
/// 转换成失败分类（timeout / connectFailed）。失败上报（debug 日志 +
/// throw）也在这里。helper 的 install（SFTP）用 [HerdrCaretInstaller]，
/// 执行用 [HerdrCaretHelperExecutor]，二者都使用这个 runner。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../command/command_request.dart';
import '../../command/command_result.dart';
import '../../ssh/ssh_client.dart';
import 'herdr_caret_helper_types.dart';

/// helper 相关命令的 SSH 执行基础。
class HerdrCaretSshRunner {
  HerdrCaretSshRunner(this._ssh);

  final SshClient _ssh;

  /// 用 ephemeral SSH 执行命令。
  ///
  /// 执行层的失败（断开、超时）归类为 [HerdrCaretHelperException]。
  /// 命令字符串可能包含敏感信息（socket / pane / 输出内容），
  /// 因此不放进异常消息。
  Future<CommandResult> exec(
    String command, {
    required Duration timeout,
  }) async {
    try {
      return await _ssh
          .execute(
            CommandRequest(
              command: command,
              transport: CommandTransportPreference.ephemeralOnly,
              output: CommandOutputRequirement.separatedOutput,
              timeout: timeout,
            ),
          )
          .timeout(timeout);
    } on TimeoutException {
      _fail(HerdrCaretHelperFailure.timeout, 'Command timed out');
    } on SshConnectionError catch (e) {
      if (e.message.toLowerCase().contains('timed out')) {
        _fail(HerdrCaretHelperFailure.timeout, 'Command timed out');
      }
      _fail(HerdrCaretHelperFailure.connectFailed, 'SSH command failed', e);
    } catch (e) {
      _fail(HerdrCaretHelperFailure.connectFailed, 'SSH command failed', e);
    }
  }

  Never _fail(
    HerdrCaretHelperFailure failure,
    String message, [
    Object? cause,
  ]) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] ${failure.name}: $message');
    }
    throw HerdrCaretHelperException(failure, message, cause);
  }
}
