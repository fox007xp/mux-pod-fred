// inventory: TMUX-COMMAND-RUNNER-000
/// tmux 命令执行与结果校验
///
/// l10n 错误消息（connTmuxCommandFailed / connTmuxOutputUnparsable）的
/// 持有者。ops 层始终通过这个类获取异常与文案。
library;

import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_lookup.dart';
import '../../command/command_request.dart';
import '../parsers/output_validator.dart';
import '../tmux_command_executor.dart';
import '../tmux_contract.dart';

/// tmux 命令的执行与输出健全性判定。
class TmuxCommandRunner {
  TmuxCommandRunner({AppLocalizations? l10n}) : _l10n = l10n;

  final AppLocalizations? _l10n;

  // inventory: TMUX-FACADE-CHECK-001
  /// 用 [CommandExecutor.execute] 执行命令，
  /// 有退出码/标准错误时抛 [TmuxCommandException]。
  ///
  /// 要求 ephemeral + separatedOutput（需要分离 stderr 的 tmux
  /// mutation / 检查类命令。Codex 根本设计评审、bug2 根治方案）。
  Future<String> run(TmuxCommandExecutor executor, String command) async {
    final result = await executor.execute(
      CommandRequest(
        command: command,
        transport: CommandTransportPreference.ephemeralOnly,
        output: CommandOutputRequirement.separatedOutput,
      ),
    );
    if (result.exitCode != 0 || result.stderr.isNotEmpty) {
      throw TmuxCommandException(
        result.stderr.isNotEmpty
            ? result.stderr.trim()
            : (_l10n ?? lookupL10n()).connTmuxCommandFailed(
                '${result.exitCode}',
              ),
      );
    }
    return result.stdout;
  }

  /// tmux 返回了输出但一条记录都解析不出来时抛出。
  ///
  /// 去程丢失分隔符的输出会以退出码 0 返回空列表，
  /// 与「没有 session」无法区分，因此不当作成功返回。
  List<T> requireRecords<T>(String output, List<T> records) {
    if (records.isEmpty && TmuxOutputValidator.hasRecordContent(output)) {
      throw TmuxOutputParseException(
        (_l10n ?? lookupL10n()).connTmuxOutputUnparsable,
      );
    }
    return records;
  }
}
