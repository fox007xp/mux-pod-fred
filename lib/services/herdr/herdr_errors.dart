// inventory: HERDR-ERR-000
/// herdr 异常分类谓词与错误码集合。
///
/// 把异常的**类型判定**（server-down / target-not-found）集中在这里。
/// 界面层的 catch 类型分流（A1/A2）使用这些谓词。纯 Dart 实现（不依赖 Flutter /
/// SSH，仅引用传输层的 [SshConnectionError] 类型）。
library;

import '../connection_error.dart';
import 'herdr_commands.dart';

// inventory: HERDR-ERR-006
/// 表示服务端未运行的错误码集合。
///
/// 用于 A1 条件 2 的机器可读判定：枚举 `herdr` CLI 以结构化错误
/// `{"error":{"code":"..."}}` 返回的服务端未运行类错误码。
const Set<String> kHerdrServerDownErrorCodes = {
  'server_not_running',
  'connection_refused',
  'socket_not_found',
  'connect_error',
  'server_unavailable',
  'not_connected',
  'no_server',
};

// inventory: HERDR-ERR-007
/// 表示目标（pane/tab/workspace）不存在的错误码集合。
const Set<String> kHerdrTargetNotFoundErrorCodes = {
  'pane_not_found',
  'tab_not_found',
  'workspace_not_found',
};

/// 将错误码转换为 [HerdrTargetNotFoundKind]。
///
/// 非 target-not-found 类错误码返回 null。供 [HerdrAdapter] 抛
/// [HerdrTargetNotFoundException] 时确定 kind 参数使用。
HerdrTargetNotFoundKind? herdrTargetNotFoundKindForCode(String? code) {
  if (code == null) return null;
  return switch (code) {
    'pane_not_found' => HerdrTargetNotFoundKind.pane,
    'tab_not_found' => HerdrTargetNotFoundKind.tab,
    'workspace_not_found' => HerdrTargetNotFoundKind.workspace,
    _ => null,
  };
}

// inventory: HERDR-ERR-008
/// 服务端未运行判定谓词（A1）。
///
/// 满足以下 **3 个条件中的任意一个** 即返回 true：
/// 1. 是 [HerdrServerNotRunningException]（来自 preflight）
/// 2. 是 [HerdrCommandException] 且 errorCode 属于服务端未运行类代码
///    （[kHerdrServerDownErrorCodes]），或 message（来自 stderr）表明连接被拒、
///    socket 不存在或服务端已停止
/// 3. SSH/传输层的**确定性断连**（[SshConnectionError]）。
///    一过性错误（超时、命令执行失败）不算 server-down
///  （交给调用方的「其他错误」分支走自动重连以自然恢复）
///
/// target-not-found **不在此列**（由单独的 [isHerdrTargetNotFound] 判定）。
/// 为防止陷入重连死循环（R1），server-down 在调用方走「停止轮询 + 通知」分支。
bool isServerDownException(Object e) {
  if (e is HerdrServerNotRunningException) return true;
  if (e is HerdrCommandException) {
    final code = e.errorCode;
    if (code != null && kHerdrServerDownErrorCodes.contains(code)) return true;
    return _messageIndicatesServerDown(e.message);
  }
  if (e is SshConnectionError) {
    return _sshErrorIndicatesConnectionLost(e.message);
  }
  return false;
}

// inventory: HERDR-ERR-010
/// 判断 [SshConnectionError] 是否表示「确定性断连（server-down）」（A1 条件 3）。
///
/// `ssh_client.dart` 中 [SshConnectionError] 也被广泛用于一过性、非 server-down 的错误
///（如超时 "Command execution timed out"、命令执行失败
/// "Failed to execute command: ..."）。若全部捕获，超时等也会误判为 server-down，
/// 导致停止轮询并弹 SnackBar 后无法自然恢复（M1 过度误报）。
///
/// 这里约定：
/// 1. 超时或命令执行失败返回 false（走调用方「其他」分支触发自动重连）
/// 2. 其余情况下仅当消息表明确定性断连（connection lost / not connected /
///    socket 或 channel closed 等）时才返回 true
bool _sshErrorIndicatesConnectionLost(String message) {
  if (_transientSshFailurePatterns.any((p) => p.hasMatch(message))) {
    return false;
  }
  return _sshConnectionLostPatterns.any((p) => p.hasMatch(message));
}

/// 表示一过性、非断连（非 server-down）的 [SshConnectionError] 消息特征正则。
final List<RegExp> _transientSshFailurePatterns = [
  RegExp(r'timed out', caseSensitive: false),
  RegExp(r'failed to execute command', caseSensitive: false),
];

/// 表示确定性断连的 [SshConnectionError] 消息特征正则（A1 条件 3）。
final List<RegExp> _sshConnectionLostPatterns = [
  RegExp(r'connection lost', caseSensitive: false),
  RegExp(r'not connected', caseSensitive: false),
  RegExp(r'disconnected', caseSensitive: false),
  RegExp(r'connection closed', caseSensitive: false),
  RegExp(r'connection reset', caseSensitive: false),
  RegExp(r'socket closed', caseSensitive: false),
  RegExp(r'channel closed', caseSensitive: false),
  RegExp(r'connection refused', caseSensitive: false),
  RegExp(r'econnrefused', caseSensitive: false),
  RegExp(r'broken pipe', caseSensitive: false),
];

// inventory: HERDR-ERR-009
/// 目标（pane/tab/workspace）不存在判定谓词。
///
/// 当异常是 [HerdrTargetNotFoundException] 实例，或 [HerdrCommandException].errorCode
/// 为 `pane_not_found` / `tab_not_found` / `workspace_not_found` 时返回 true。
/// target-not-found 不触发重连，而是走重新解析（`HerdrSnapshotCache.get(force: true)`）
/// → 终态上报的分支（A2）。
bool isHerdrTargetNotFound(Object e) {
  if (e is HerdrTargetNotFoundException) return true;
  if (e is HerdrCommandException) {
    final code = e.errorCode;
    if (code != null && kHerdrTargetNotFoundErrorCodes.contains(code)) {
      return true;
    }
  }
  return false;
}

// inventory: HERDR-ERR-011
/// 不支持按键（`invalid_key`）的错误码集合。
///
/// 通过 Q-07 全按键发送路径（`PaneKeyMap`）后正常不会再发生，但作为万一
/// `send-keys` 拒绝未知键名时的**防御性**分类保留（R9）。
const Set<String> kHerdrInvalidKeyErrorCodes = {'invalid_key'};

// inventory: HERDR-ERR-012
/// 不支持按键判定谓词。
///
/// [HerdrCommandException].errorCode 为 `invalid_key` 时返回 true。UI 根据此
/// 谓词给出「该按键无法发送到 herdr」的防御性 SnackBar 提示（T19）。
/// 与 target-not-found、server-down 相互独立。
bool isHerdrInvalidKey(Object e) {
  if (e is HerdrCommandException) {
    final code = e.errorCode;
    if (code != null && kHerdrInvalidKeyErrorCodes.contains(code)) {
      return true;
    }
  }
  return false;
}

/// 判断来自 message / stderr 的文本是否表明「连接被拒、socket 不存在或服务端已停止」。
bool _messageIndicatesServerDown(String message) {
  for (final pattern in _serverDownMessagePatterns) {
    if (pattern.hasMatch(message)) return true;
  }
  return false;
}

/// 表示服务端未运行的消息匹配正则（A1 条件 2 的文本判定）。
final List<RegExp> _serverDownMessagePatterns = [
  RegExp(r'connection refused', caseSensitive: false),
  RegExp(r'econnrefused', caseSensitive: false),
  RegExp(r'failed to connect', caseSensitive: false),
  RegExp(r'(connect to|connecting to).*socket', caseSensitive: false),
  RegExp(r'socket.*(not found|does not exist|no such)', caseSensitive: false),
  RegExp(r'no such file or directory', caseSensitive: false),
  RegExp(
    r'server.*(not running|not started|stopped|unavailable)',
    caseSensitive: false,
  ),
];
