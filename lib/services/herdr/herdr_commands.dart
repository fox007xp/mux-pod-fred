// inventory: HERDR-CMD-000
/// herdr CLI 命令字符串拼装与 preflight 检查。
///
/// 实现采用 CLI 优先方案（直连 socket 留到后续里程碑）。命令通过
/// [BackendAdapter.execWithExitCode] 执行。
library;

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_lookup.dart';
import 'herdr_models.dart';
import 'herdr_version.dart';

// inventory: HERDR-CMD-001
/// 拼装 herdr CLI 命令字符串的辅助工具。
class HerdrCommands {
  HerdrCommands._();

  // inventory: HERDR-CMD-002
  /// 返回完整层级（workspace/tab/pane/layout）的 JSON 快照。
  static String snapshot() => 'herdr api snapshot';

  // inventory: HERDR-CMD-004
  /// 用于检查协议版本的 status 命令（JSON 输出）。
  static String preflightCommand() => 'herdr status --json';

  // inventory: HERDR-CMD-005
  /// 读取窗格内容（用于显示）。
  ///
  /// 命令形式：
  /// `herdr pane read <pane_id> --source <source> [--lines N] [--raw]`
  /// - [paneId]：要读取的窗格 ID（如 "w1:p1"，放在命令首位）。
  /// - [source]：`'visible'`（可见区域）或 `'recent'`（含历史缓冲）。
  /// - [lines]：读取行数（null 表示全部）。
  /// - [ansi]：为 true 时附加 `--raw`，返回带 ANSI 转义的文本。
  static String paneRead(
    String paneId, {
    String source = 'recent',
    int? lines,
    bool ansi = false,
  }) {
    final parts = ['herdr', 'pane', 'read', paneId, '--source', source];
    if (lines != null) parts.addAll(['--lines', lines.toString()]);
    if (ansi) parts.add('--raw');
    return parts.join(' ');
  }

  // ===== 变更类命令（Q-02/Q-03/Q-06/Q-07，CLI 形式来自 T0 实测）=====

  // inventory: HERDR-CMD-100
  /// 向窗格发送文本（Q-06：粘贴、copy-mode、图片路径发送的基础能力）。
  ///
  /// 命令形式：`herdr pane send-text <pane_id> <text>`
  /// 成功时 stdout 为空（R7）。[text] 用 shell 引号包裹（支持多行与 Unicode；
  /// `send-text` 原样透传字节，G4 实测）。
  static String paneSendText(String paneId, String text) {
    return 'herdr pane send-text $paneId ${_shellQuote(text)}';
  }

  // inventory: HERDR-CMD-101
  /// 向窗格发送按键（Q-07：使用经 `PaneKeyMap` 映射后的发送路径与键名）。
  ///
  /// 命令形式：`herdr pane send-keys <pane_id> <key>`
  /// 原生支持的按键为 F1-F12、基础键、方向键、C-c（T0 实测 1-a）。被拒按键通过
  /// `paneSendText` 发送转义序列或控制字符。
  static String paneSendKeys(String paneId, String keyName) {
    return 'herdr pane send-keys $paneId $keyName';
  }

  // inventory: HERDR-CMD-102
  /// 按方向切换焦点（指定 `--pane`）。
  ///
  /// 命令形式：`herdr pane focus --direction <dir> --pane <pane_id>`
  /// [direction]：`'up'` / `'down'` / `'left'` / `'right'`。
  /// 无相邻窗格时不报错，而是返回 `reason:"no_neighbor"` + `changed:false`
  ///（T0 实测 5-b，视为软失败）。
  static String paneFocus(String paneId, String direction) {
    return 'herdr pane focus --direction $direction --pane $paneId';
  }

  // inventory: HERDR-CMD-103
  /// 返回各方向是否存在相邻窗格。
  ///
  /// 命令形式：`herdr pane edges --pane <pane_id>`
  /// 响应包含 `{up,down,left,right}` 布尔值和布局信息（T0 实测 5-a）。
  static String paneEdges(String paneId) {
    return 'herdr pane edges --pane $paneId';
  }

  // inventory: HERDR-CMD-104
  /// 相对分数调整窗格尺寸（Q-04）。
  ///
  /// 命令形式：
  /// `herdr pane resize --direction <dir> --amount <FLOAT> --pane <pane_id>`
  /// [amount] 是叠加到当前比例上的增量，结果夹在 [0.1, 0.9] 之间，
  /// 单次 delta 上限为 0.5（T0 实测 4-b）。
  static String paneResize(String paneId, String direction, double amount) {
    return 'herdr pane resize --direction $direction '
        '--amount ${amount.toString()} --pane $paneId';
  }

  // inventory: HERDR-CMD-105
  /// 窗格缩放切换。
  ///
  /// 命令形式：`herdr pane zoom --pane <pane_id> --<mode>`
  /// [mode]：`'toggle'` / `'on'` / `'off'`（默认 `'toggle'`）。
  static String paneZoom(String paneId, {String mode = 'toggle'}) {
    return 'herdr pane zoom --pane $paneId --$mode';
  }

  // inventory: HERDR-CMD-106
  /// 修改窗格标签。
  ///
  /// 命令形式：`herdr pane rename <pane_id> <label>...`
  static String paneRename(String paneId, String label) {
    return 'herdr pane rename $paneId ${_shellQuote(label)}';
  }

  // inventory: HERDR-CMD-107
  /// 关闭窗格（**破坏性关闭的唯一入口**，Q-03）。
  ///
  /// 命令形式：`herdr pane close <pane_id>`
  /// 关闭最后一个窗格会连锁结束 tab → workspace（生命周期实测，R2）。
  /// 目标不存在时返回 `pane_not_found`（`isHerdrTargetNotFound`）。
  static String paneClose(String paneId) {
    return 'herdr pane close $paneId';
  }

  // inventory: HERDR-CMD-108
  /// 分割窗格。
  ///
  /// 命令形式：
  /// `herdr pane split <pane_id> --direction <dir> [--ratio <FLOAT>] [--cwd <path>]`
  /// [direction]：`'right'` / `'down'`。
  /// 响应不包含布局（返回 `pane_info`，T0 实测 6-a），刷新布局需另外请求 `api snapshot`。
  static String paneSplit(
    String paneId,
    String direction, {
    double? ratio,
    String? cwd,
  }) {
    final parts = ['herdr', 'pane', 'split', paneId, '--direction', direction];
    if (ratio != null) parts.addAll(['--ratio', ratio.toString()]);
    if (cwd != null && cwd.isNotEmpty) {
      parts.addAll(['--cwd', _shellQuote(cwd)]);
    }
    return parts.join(' ');
  }

  // inventory: HERDR-CMD-109
  /// 创建标签页（Q-05）。
  ///
  /// 命令形式：
  /// `herdr tab create --workspace <workspace_id> [--cwd <path>] [--label <label>] [--focus|--no-focus]`
  /// 响应不含布局（返回 `.result.tab.tab_id` / `.result.root_pane.pane_id`，见 herdr 0.7.5 CLI 参考）。
  /// 更新布局需另外请求 `api snapshot`。
  /// [focus]：null 时省略该参数（herdr 默认行为：焦点不变），true 传 `--focus`，
  /// false 传 `--no-focus`（显式声明不移动焦点）。
  static String tabCreate(
    String workspaceId, {
    String? label,
    String? cwd,
    bool? focus,
  }) {
    final parts = ['herdr', 'tab', 'create', '--workspace', workspaceId];
    if (cwd != null && cwd.isNotEmpty) {
      parts.addAll(['--cwd', _shellQuote(cwd)]);
    }
    if (label != null && label.isNotEmpty) {
      parts.addAll(['--label', _shellQuote(label)]);
    }
    if (focus == true) {
      parts.add('--focus');
    } else if (focus == false) {
      parts.add('--no-focus');
    }
    return parts.join(' ');
  }

  // inventory: HERDR-CMD-110
  /// 关闭标签页。
  ///
  /// 命令形式：`herdr tab close <tab_id>`
  /// 关闭 workspace 中最后一个标签页会连锁关闭该 workspace
  ///（herdr 0.7.5 CLI 参考）。目标不存在时返回 `tab_not_found`
  ///（`isHerdrTargetNotFound`）。
  static String tabClose(String tabId) {
    return 'herdr tab close $tabId';
  }

  // inventory: HERDR-CMD-111
  /// 修改标签页名称。
  ///
  /// 命令形式：`herdr tab rename <tab_id> <label>`
  static String tabRename(String tabId, String label) {
    return 'herdr tab rename $tabId ${_shellQuote(label)}';
  }

  // inventory: HERDR-CMD-112
  /// 聚焦标签页。
  ///
  /// 命令形式：`herdr tab focus <tab_id>`
  static String tabFocus(String tabId) {
    return 'herdr tab focus $tabId';
  }

  // inventory: HERDR-CMD-113
  /// 创建工作区（Q-05）。
  ///
  /// 命令形式：
  /// `herdr workspace create [--cwd <path>] [--label <label>] [--focus|--no-focus]`
  /// 创建工作区时会同时创建首个 tab 与 root pane。响应不含布局（返回
  /// `.result.workspace.workspace_id` / `.result.tab.tab_id` /
  /// `.result.root_pane.pane_id`，见 herdr 0.7.5 CLI 参考）。
  /// [focus]：null 时省略该参数（herdr 默认：焦点不变），true 传 `--focus`，
  /// false 传 `--no-focus`（显式声明）。
  static String workspaceCreate({String? label, String? cwd, bool? focus}) {
    final parts = ['herdr', 'workspace', 'create'];
    if (cwd != null && cwd.isNotEmpty) {
      parts.addAll(['--cwd', _shellQuote(cwd)]);
    }
    if (label != null && label.isNotEmpty) {
      parts.addAll(['--label', _shellQuote(label)]);
    }
    if (focus == true) {
      parts.add('--focus');
    } else if (focus == false) {
      parts.add('--no-focus');
    }
    return parts.join(' ');
  }

  // inventory: HERDR-CMD-114
  /// 关闭工作区。
  ///
  /// 命令形式：`herdr workspace close <workspace_id>`
  /// 目标不存在时返回 `workspace_not_found`（`isHerdrTargetNotFound`）。
  static String workspaceClose(String workspaceId) {
    return 'herdr workspace close $workspaceId';
  }

  // inventory: HERDR-CMD-115
  /// 修改工作区标签。
  ///
  /// 命令形式：`herdr workspace rename <workspace_id> <label>`
  static String workspaceRename(String workspaceId, String label) {
    return 'herdr workspace rename $workspaceId ${_shellQuote(label)}';
  }

  // inventory: HERDR-CMD-116
  /// 聚焦工作区。
  ///
  /// 命令形式：`herdr workspace focus <workspace_id>`
  static String workspaceFocus(String workspaceId) {
    return 'herdr workspace focus $workspaceId';
  }

  /// 用 shell 引号包裹字符串，内部的 `'` 转义为 `'\''`。
  ///
  /// 命令经 SSH 交给 shell 执行，通过引用保证包含空格、换行、Unicode
  /// 的文本（send-text / 重命名标签 / split cwd）能安全传输。
  ///
  /// **含控制字符（0x00-0x1F / 0x7F）时改用 bash 的 ANSI-C 引用语法（`$'...'`）**。
  /// 若只用普通单引号包裹，命令行里的控制字符（Ctrl+A 移到行首、Ctrl+O 历史操作、
  /// Ctrl+E 移到行尾等）会被交互式 shell 的 readline 当作按键解释掉。
  /// 用 `$'...'` 则把控制字符以 `\xHH` 字面形式发送，执行时由 bash 还原为控制字节，
  /// 不会被 readline 吞掉。
  static String _shellQuote(String value) {
    if (value.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
      final buffer = StringBuffer("\$'");
      for (final rune in value.runes) {
        if (rune < 0x20 || rune == 0x7f) {
          buffer.write('\\x${rune.toRadixString(16).padLeft(2, '0')}');
        } else if (rune == 0x5c) {
          // backslash
          buffer.write(r'\\');
        } else if (rune == 0x27) {
          // single quote
          buffer.write(r"\'");
        } else {
          buffer.writeCharCode(rune);
        }
      }
      buffer.write("'");
      return buffer.toString();
    }
    return "'${value.replaceAll("'", r"'\''")}'";
  }
}

// inventory: HERDR-ERR-001
/// 表示 herdr CLI 执行失败的异常。
///
/// 当命令非零退出或输出格式不符合预期时抛出。
class HerdrCommandException implements Exception {
  /// 错误消息。
  final String message;

  /// 命令退出码（未知时为 null）。
  final int? exitCode;

  /// 结构化错误 JSON 中的 `error.code`（机器可读）。
  ///
  /// 当 stdout 或 stderr 之一符合 `{"error":{"code":"...","message":"..."}}`
  /// 格式时提取（没有则为 null）。供 `isServerDownException` /
  /// `isHerdrTargetNotFound`（herdr_errors.dart）分类使用。
  final String? errorCode;

  /// 原始异常（可选）。
  final Object? cause;

  HerdrCommandException(
    this.message, {
    this.exitCode,
    this.errorCode,
    this.cause,
  });

  @override
  String toString() => 'HerdrCommandException: $message';
}

// inventory: HERDR-ERR-004
/// 目标（pane/tab/workspace）不存在的类型枚举。
enum HerdrTargetNotFoundKind {
  /// pane 不在（errorCode: `pane_not_found`）
  pane,

  /// tab 不在（errorCode: `tab_not_found`）
  tab,

  /// workspace 不在（errorCode: `workspace_not_found`）
  workspace,
}

// inventory: HERDR-ERR-005
/// 表示目标 pane/tab/workspace 不存在的异常。
///
/// 当 [HerdrAdapter] 检测到 target-not-found 类 errorCode（`pane_not_found` /
/// `tab_not_found` / `workspace_not_found`）时抛出。
///
/// 不继承 [HerdrCommandException]（不改变既有异常继承体系；把异常「类型」分开，
/// 避免 catch 顺序不当被误判成 server-down）。判定由 `isHerdrTargetNotFound`
///（herdr_errors.dart）完成。
class HerdrTargetNotFoundException implements Exception {
  /// 不存在的目标类型。
  final HerdrTargetNotFoundKind kind;

  /// 错误消息（来自 stdout/stderr）。
  final String message;

  /// 结构化错误 JSON 的 `error.code`（如 `pane_not_found`）。
  final String? errorCode;

  /// 命令退出码（未知时为 null）。
  final int? exitCode;

  /// 原始异常（可选）。
  final Object? cause;

  const HerdrTargetNotFoundException({
    required this.kind,
    required this.message,
    this.errorCode,
    this.exitCode,
    this.cause,
  });

  @override
  String toString() => 'HerdrTargetNotFoundException($kind): $message';
}

// inventory: HERDR-ERR-002
/// preflight 发现协议版本不受支持（低于 17）时抛出的异常。
class HerdrProtocolMismatchException implements Exception {
  /// 支持的最低协议版本号（17）。
  final int supported;

  /// 实际检测到的协议版本号。
  final int actual;

  HerdrProtocolMismatchException({
    required this.supported,
    required this.actual,
  });

  @override
  String toString() =>
      'HerdrProtocolMismatchException: protocol $actual is not supported '
      '(minimum $supported)';
}

// inventory: HERDR-ERR-003
/// preflight 发现 herdr 服务端未运行时抛出的异常。
///
/// 与协议不匹配（[HerdrProtocolMismatchException]）区分开，明确告诉用户
/// 「服务端未启动」。实测未运行时 `server.protocol` 为 null，解析器会转成 0，
/// 若只做协议号判断会误报成版本不支持（通过 `HerdrServerNotRunningException` 解决）。
///
/// 不继承既有的 `HerdrCommandException`（避免在连接页的 catch 顺序中被
/// 误显示为「未找到 herdr」）。
class HerdrServerNotRunningException implements Exception {
  /// 面向用户的提示文案。
  final String message;

  /// [l10n] 可选，为 null 时通过 [lookupL10n]（语言缓存）解析。
  /// 缓存未设置时使用系统语言环境（测试环境为 en），保持英文兼容。
  HerdrServerNotRunningException({AppLocalizations? l10n})
    : message = (l10n ?? lookupL10n()).connHerdrServerNotRunning;

  @override
  String toString() => 'HerdrServerNotRunningException: $message';
}

// inventory: HERDR-PREFLIGHT-001
/// preflight 校验：从 `herdr status --json` 结果验证协议版本（最低 17）。
///
/// 命令执行由 [HerdrAdapter.preflight] 完成，本类只负责校验。服务端未运行时
/// 抛 [HerdrServerNotRunningException]，协议号低于 17 时抛
/// [HerdrProtocolMismatchException]（G6 共识 #2、#6：最低 17，即 17 及以上）。
class HerdrPreflight {
  HerdrPreflight._();

  /// 支持的协议版本号。
  static const int supportedProtocol = kHerdrMinSupportedProtocol;

  // inventory: HERDR-PREFLIGHT-002
  /// 校验 [status] 的客户端/服务端协议号均不低于 17。
  ///
  /// 校验顺序：
  /// 1. 服务端未运行（[HerdrStatus.running] == false）时抛
  ///    [HerdrServerNotRunningException]（先于协议版本检查）。
  /// 2. 客户端或服务端协议号低于 17 时抛 [HerdrProtocolMismatchException]。
  ///
  /// 校验通过后原样返回 [status]。
  static HerdrStatus validate(HerdrStatus status, {AppLocalizations? l10n}) {
    // 服务端未运行要用专属异常报告，优先于协议不匹配。
    // 实测未运行时 `server.protocol` 为 null，`_asInt` 会转成 0，
    // 只看协议号会误报为「协议版本 0 不受支持」。
    if (!status.running) {
      throw HerdrServerNotRunningException(l10n: l10n);
    }
    final client = status.clientProtocol;
    final server = status.serverProtocol;
    if (!isHerdrProtocolSupported(client) ||
        !isHerdrProtocolSupported(server)) {
      // 以更具体的一方（优先取 server）作为实际版本号上报。
      final actual = !isHerdrProtocolSupported(server) ? server : client;
      throw HerdrProtocolMismatchException(
        supported: supportedProtocol,
        actual: actual,
      );
    }
    return status;
  }
}
