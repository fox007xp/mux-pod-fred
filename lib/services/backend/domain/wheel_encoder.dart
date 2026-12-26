// inventory: WHEEL-ENCODER-000
/// 滚动发送的种类。
///
/// [ScrollSendKind.wheel] 发送 SGR 1006 鼠标协议的滚轮事件
/// （`ESC[<64;X;YM` = 上 / `ESC[<65;X;YM` = 下），
/// [ScrollSendKind.key] 发送 PgUp / PgDn 键（`ESC[5~` / `ESC[6~`）。
/// 由 UI 通过发送方式开关（设置项 `scrollSendInput`）选择。
enum ScrollSendKind { wheel, key }

// inventory: WHEEL-ENCODER-001
/// SGR 1006 滚轮 / PgUp、PgDn 的编码纯函数。
///
/// 为了让 UI（`TerminalScreen` 的合并发送）与 backend（[PaneWriter.sendScroll]）
/// 两边都能复用，把编码字符串的生成集中到一处
/// （D10）。**纯函数**（同步、无副作用、不 throw）。
///
/// 转义值的依据：
/// - SGR 1006 滚轮：按钮号 64 = 上 / 65 = 下（xterm 鼠标协议）。
///   坐标在发送侧没有意义，默认取最小值 `1;1`（D7）。
/// - PgUp / PgDn：xterm 的 CSI 序列 `ESC[5~` / `ESC[6~`
///   （与 `herdr_keymap.dart` 的 PPage / NPage 取值相同，G4 实测为二进制原样透传）。
class WheelEncoder {
  const WheelEncoder._();

  /// 返回 [ticks] 个拼接起来的 SGR 1006 滚轮事件。
  ///
  /// [up] 为 true 时是向上滚动（按钮 64），false 时是向下滚动
  /// （按钮 65）。[x] / [y] 是 SGR 坐标（默认 `1;1`，D7）。
  /// [ticks] 小于等于 1 时返回空字符串（纯函数、不 throw）。
  static String encodeSgr({
    required bool up,
    required int ticks,
    int x = 1,
    int y = 1,
  }) {
    if (ticks <= 0) return '';
    final button = up ? 64 : 65;
    final seq = '\x1b[<$button;$x;${y}M';
    return seq * ticks;
  }

  /// 返回 [ticks] 个拼接起来的 PgUp（[up] true = `ESC[5~`）/ PgDn（[up] false = `ESC[6~`）
  /// 序列。
  ///
  /// [ticks] 小于等于 1 时返回空字符串（纯函数、不 throw）。
  static String encodePage({required bool up, required int ticks}) {
    if (ticks <= 0) return '';
    final seq = up ? '\x1b[5~' : '\x1b[6~';
    return seq * ticks;
  }
}
