import 'dart:math';

// inventory: SHELL-PROTO-001
/// 负责构造标记（发送侧）。
///
/// 职责只有「生成用 START/END/RC 标记包裹命令的字符串」。
/// 从字节流中提取标记区间（[ShellMarkerScanner]）以及
/// 解释提取结果含义（[ShellOutputParser]）都不归它管。
///
/// **nonce 按实例生成**（禁止单例、禁止 static 共享）。
/// 如果用静态常量，运行在用户 tmux pane 里的程序就能
/// 准确输出 END 标记，从而伪造、截断捕获输出。
/// 每个 PersistentShell 生成一个实例，为每个会话发放不可预测的
/// nonce，以此防止这种伪造（SHELL-002）。
class ShellMarkerProtocol {
  // inventory: SHELL-002
  /// 标记的核心文本（按实例随机生成的 nonce）
  final String markerId = _generateMarkerId();

  // inventory: SHELL-003
  /// 检测命令开始的标记（带 \x01 前缀/后缀）
  ///
  /// 加入 \x01（SOH 控制字符），以便与 shell 回显文本里的
  /// 字面量字符串（`\x01`=4 个字符）区分开。
  /// 只有 printf 的实际输出包含字节 0x01，所以回显里不会匹配。
  late final String startMarker = '\x01###START_$markerId###\x01';

  // inventory: SHELL-004
  /// 检测命令结束的标记
  late final String endMarker = '\x01###END_$markerId###\x01';

  /// printf 用的标记字符串（在 shell 命令中使用）
  late final String printfStartMarker =
      r'\x01###START_'
      '$markerId'
      r'###\x01';
  late final String printfEndMarker =
      r'\x01###END_'
      '$markerId'
      r'###\x01';

  /// RC（退出码）回显的标记（printf 用、字符串版）。
  ///
  /// 以 `\x01###RC_<markerId>###:<code>\n` 的形式输出。标记里带上
  /// 随机的 [markerId]，避免与命令输出中偶然出现的
  /// 字面量字符串冲突（与 START/END 标记同一思路）。
  late final String printfRcMarker =
      r'\x01###RC_'
      '$markerId'
      r'###:';

  /// 用于从输出中提取 RC 回显的字符串版标记。
  late final String rcMarker = '\x01###RC_$markerId###:';

  /// 构造用 START/END 标记包裹 [command] 的发送字符串。
  ///
  /// [captureExitCode] 为 true 时，在命令后面追加
  /// `; printf '\x01###RC_<markerId>###:%d\n' "$?"`，把退出码
  /// 埋进标记（由 parser 侧从输出中提取）。为 false 时
  /// 沿用与原来 [exec] 相同的包裹方式（不带 RC 回显）。
  ///
  /// 用 printf 输出标记（包含 \x01 字节）
  /// 用 printf 而不是 echo：shell 回显里显示的是字面量 '\x01'（4 个字符），
  /// 而 printf 的实际输出包含字节 0x01。
  /// 这样就能可靠区分回显里的标记和实际输出的标记。
  String buildCommand(String command, {required bool captureExitCode}) {
    final rcEcho = captureExitCode
        ? "; __muxpod_rc=\$?; printf '$printfRcMarker%d\\n' \"\$__muxpod_rc\""
        : '';
    return "printf '$printfStartMarker\\n'; $command$rcEcho;"
        " printf '$printfEndMarker\\n'\n";
  }

  // inventory: SHELL-007
  /// 生成不可预测的标记 ID（16 位十六进制 = 64bit）。
  ///
  /// 使用 Random.secure，防止用户 pane 内的程序猜出标记字符串
  /// 从而伪造捕获输出。
  static String _generateMarkerId() {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
