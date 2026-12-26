// inventory: TMUX-CONTENT-OPS-000
/// 窗格内容获取的领域操作
///
/// 封装 pollPane 标记合成与切分、capturePane 末尾换行剔除等行为约定。
/// （接上句）。
library;

import 'dart:math';

import '../../command/command_request.dart';
import '../commands/content_commands.dart';
import '../exec/command_runner.dart';
import '../parsers/content_parser.dart';
import '../tmux_command_executor.dart';
import '../tmux_models.dart';

/// pollPane 分段分隔标记的正则模式。
/// 命令下发时嵌入随机 ID，解析端按模式匹配提取
/// （测试 fixture 可用任意 ID 构造标记）。
final RegExp _pollSeparatorPattern = RegExp(r'\x01###POLL_[0-9a-f]+###\x01');

/// pollPane 测试与生产共用的辅助：分隔标记字符串的字节形式。
/// [id] 传入十六进制字符串。
String tmuxPollSeparator(String id) => '\x01###POLL_$id###\x01';

/// 窗格内容获取的领域操作封装。
class TmuxContentOperations {
  TmuxContentOperations(this._runner);

  final TmuxCommandRunner _runner;

  /// pollPane 用的标记 ID（每次调用随机生成）。
  static String _generatePollMarkerId() {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  // inventory: TMUX-FACADE-CONTENT-001
  Future<TmuxPaneSnapshot> pollPane(
    TmuxCommandExecutor executor, {
    required String target,
    int historyLines = -120,
  }) async {
    // 用带随机 ID 的分段分隔标记精确区分内容/光标/模式输出。
    // 若按换行数量倒推切分，当 capture-pane 最后一行为空行时，末尾换行会被
    // 当成「与光标行的分隔符」消费掉，导致末尾空行丢失、光标位置向上偏移一行
    // （Issue #70 在数据层的根因）。标记两侧用 \x01（SOH）包裹，与 PersistentShell 一样，
    // 从而区分 shell 回显（字面 4 字符 `\x01`）与真实输出字节（0x01 字节）。
    // （接上句）。
    final markerId = _generatePollMarkerId();
    final printfSep =
        r'\x01###POLL_'
        '$markerId'
        r'###\x01';
    final combined =
        "printf '$printfSep\\n'; "
        '${TmuxContentCommands.capture(target, escapeSequences: true, startLine: historyLines)}; '
        "printf '$printfSep'; "
        '${TmuxContentCommands.cursorPosition(target)}; '
        "printf '$printfSep'; "
        '${TmuxContentCommands.getMode(target)}; '
        "printf '$printfSep'";
    final result = await executor.execute(
      CommandRequest(
        command: combined,
        transport: CommandTransportPreference.persistentPreferred,
        output: CommandOutputRequirement.outputOnly,
      ),
    );
    final output = result.primaryOutput;

    String contentOutput;
    String cursorOutput;
    String paneModeOutput;

    // 在输出中按模式匹配提取分隔标记（ID 每次调用随机生成）。
    final sepMatches = _pollSeparatorPattern.allMatches(output).toList();
    if (sepMatches.length >= 3) {
      // 标记分隔结构：[\n + capture] [cursor\n] [mode\n]
      // - 内容部分：只去掉开头 printf 产生的一个 \n，并去掉末尾 capture 最后一行的
      // 一个换行（消除 split 空元素伪影，空行本身保留）。
      // - cursor/mode 部分：去掉各段末尾的换行。
      var capture = output.substring(sepMatches[0].end, sepMatches[1].start);
      if (capture.startsWith('\n')) capture = capture.substring(1);
      if (capture.endsWith('\n')) {
        capture = capture.substring(0, capture.length - 1);
      }
      contentOutput = capture;
      cursorOutput = output
          .substring(sepMatches[1].end, sepMatches[2].start)
          .trimRight();
      var mode = output.substring(sepMatches[2].end, sepMatches[3].start);
      if (mode.startsWith('\n')) mode = mode.substring(1);
      paneModeOutput = mode;
    } else {
      // 回退兼容（测试 fixture 等不含标记的输出）：沿用旧的倒推切分逻辑。
      final modeCut = output.lastIndexOf('\n');
      paneModeOutput = modeCut >= 0 ? output.substring(modeCut + 1) : '';
      final beforeMode = modeCut >= 0 ? output.substring(0, modeCut) : '';
      final curCut = beforeMode.lastIndexOf('\n');
      cursorOutput = curCut >= 0 ? beforeMode.substring(curCut + 1) : '';
      contentOutput = curCut >= 0 ? beforeMode.substring(0, curCut) : '';
    }

    var cursorX = 0, cursorY = 0, paneWidth = 0, paneHeight = 0;
    final cursorTrimmed = cursorOutput.trim();
    if (cursorTrimmed.isNotEmpty) {
      final parts = cursorTrimmed.split(',');
      if (parts.length >= 4) {
        cursorX = int.tryParse(parts[0]) ?? 0;
        cursorY = int.tryParse(parts[1]) ?? 0;
        paneWidth = int.tryParse(parts[2]) ?? 0;
        paneHeight = int.tryParse(parts[3]) ?? 0;
      }
    }
    final content = TmuxContentParser.parse(
      contentOutput,
      width: paneWidth,
      height: paneHeight,
      stripTrailingEmptyLines: false,
    );
    return TmuxPaneSnapshot(
      content: content,
      cursorX: cursorX,
      cursorY: cursorY,
      paneWidth: paneWidth,
      paneHeight: paneHeight,
      paneMode: paneModeOutput.trim(),
    );
  }

  // inventory: TMUX-FACADE-CONTENT-002
  Future<TmuxPaneContent> capturePane(
    TmuxCommandExecutor executor, {
    required String target,
    int? startLine,
    int? endLine,
    bool escapeSequences = true,
  }) async {
    final output = await _runner.run(
      executor,
      TmuxContentCommands.capture(
        target,
        escapeSequences: escapeSequences,
        startLine: startLine,
        endLine: endLine,
      ),
    );
    final processedOutput = output.endsWith('\n')
        ? output.substring(0, output.length - 1)
        : output;
    return TmuxContentParser.parse(
      processedOutput,
      stripTrailingEmptyLines: false,
    );
  }

  // inventory: TMUX-FACADE-HIST-001
  Future<void> setHistoryLimit(
    TmuxCommandExecutor executor,
    int lines, {
    required String target,
  }) async {
    await _runner.run(
      executor,
      TmuxContentCommands.setHistoryLimit(lines, target: target),
    );
  }
}
