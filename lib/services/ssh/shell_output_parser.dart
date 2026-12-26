import 'dart:convert';
import 'dart:typed_data';

// inventory: SHELL-PARSE-001
/// 负责解析扫描器切分出的原始结果语义的纯函数集合。
///
/// 职责仅限于「起止标记间字节做 UTF-8 解码、CR 换行规范化、提取 RC 退出码回显、
/// 去掉首尾换行」。不负责标记字符串构造（[ShellMarkerProtocol]）与
/// 字节流扫描（[ShellMarkerScanner]），不持有任何状态。
class ShellOutputParser {
  /// 把标记之间的字节数组 [between] 解析为命令输出文本。
  ///
  /// [captureExitCode] 为 true 时，从末尾提取 RC 回显标记
  /// （`\x01###RC_<id>###:<code>\n`）用 [rcMarker] 匹配，从输出中移除
  /// 并返回其中的退出码数值。
  static ({String output, int? exitCode}) parse(
    Uint8List between, {
    required String rcMarker,
    required bool captureExitCode,
  }) {
    // 对标记间字节做 UTF-8 解码（避免多字节字符边界被截断）
    var result = utf8.decode(between, allowMalformed: true);

    // PTY 输出可能把换行转成 \r\n 或 \r，因此统一规范化
    // 实测现象：macOS PTY 下统计到 newlines=0, CRs=19（\n 被转换成了 \r）
    result = result.replaceAll(RegExp(r'\r\n?'), '\n');

    // 供 execWithExitCode 使用：提取末尾的 RC 回显（\x01###RC_<id>###:<code>\x01\n）。
    // 因为退出码回显必定追加在命令输出最末尾，所以从最后一次出现位置提取
    // 退出码并从输出中剔除（退出码读取到下一个 \x01 或换行为止）。
    int? exitCode;
    if (captureExitCode) {
      final rcIndex = result.lastIndexOf(rcMarker);
      if (rcIndex >= 0) {
        final codeText = result.substring(rcIndex + rcMarker.length);
        final terminator = codeText.indexOf('\x01');
        final codeEnd = terminator >= 0 ? terminator : codeText.indexOf('\n');
        final code = codeEnd >= 0 ? codeText.substring(0, codeEnd) : codeText;
        exitCode = int.tryParse(code.trim());
        // 移除 RC 回显行（连同末尾的 \x01 终止符和前面的换行一起移除）
        result = result.substring(0, rcIndex);
        if (result.endsWith('\n')) {
          result = result.substring(0, result.length - 1);
        }
      }
    }

    // 去掉首尾的换行符
    if (result.startsWith('\n')) {
      result = result.substring(1);
    }
    if (result.endsWith('\n')) {
      result = result.substring(0, result.length - 1);
    }

    return (output: result, exitCode: exitCode);
  }
}
