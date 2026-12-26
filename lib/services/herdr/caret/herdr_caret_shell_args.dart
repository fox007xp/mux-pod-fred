// inventory: HERDR-CARET-ARGS-000
/// 用于向远程 shell 安全传值的静态工具。
///
/// 负责 client socket 推导（与 `derive_client_socket_from_api_socket` 同一规则）、
/// pane ID 校验、POSIX single-quote 转义。值必须先校验并加引号
/// 之后才能作为 shell 参数使用（安全规则 L1）。
library;

import 'package:path/path.dart' as p;

/// shell 参数的构造与校验（无状态、静态）。
class HerdrCaretShellArgs {
  /// 从 API socket（`herdr status --json` 的 `server.socket`）
  /// 推导 client socket。
  ///
  /// 与 `derive_client_socket_from_api_socket` 相同的规则：
  /// 同目录下的 `file_stem + "-client.sock"`。
  /// dirname 为 `.`（裸文件名）时不加 `./` 直接返回。
  static String deriveClientSocket(String apiSocket) {
    final dir = p.posix.dirname(apiSocket);
    final stem = p.posix.basenameWithoutExtension(apiSocket);
    final name = '$stem-client.sock';
    return dir == '.' ? name : p.posix.join(dir, name);
  }

  /// pane ID 的格式校验（长度 1..64、可打印 ASCII、无控制字符）。
  ///
  /// 不在客户端伪造格式，只有通过该校验的值
  /// 才能作为 shell 参数使用。
  static bool isValidPaneId(String paneId) {
    if (paneId.isEmpty || paneId.length > 64) return false;
    for (final unit in paneId.codeUnits) {
      if (unit < 0x20 || unit > 0x7E) return false;
    }
    return true;
  }

  /// POSIX single-quote 转义（`'...'` 内的 `'` 写成 `'\''`）。
  static String shellQuote(String arg) => "'${arg.replaceAll("'", r"'\''")}'";
}
