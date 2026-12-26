import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/command/command_result.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'package:flutter_muxpod/services/tmux/tmux_backend.dart';
import 'package:flutter_muxpod/services/tmux/commands/window_commands.dart';
import 'package:flutter_muxpod/services/tmux/tmux_command_executor.dart';
import 'package:flutter_muxpod/services/tmux/tmux_executable_resolver.dart';
import 'fake_sftp_client.dart';

/// [SshClient]（MuxPod 封装类）的手写 fake。
///
/// 为测试提供执行日志与 fixture 响应。
class FakeSshClient extends SshClient
    implements TmuxCommandExecutor, TmuxPathDetector, BackendAdapter {
  @override
  SshConnectionState state = SshConnectionState.connected;

  @override
  bool get isConnected => state == SshConnectionState.connected;

  @override
  String? lastError;

  /// 检测/解析得到的 tmux 路径（供 [TmuxCommandExecutor.tmuxPath] 使用）。
  String? executablePath;

  /// 用户指定的可执行文件路径（供 [BackendAdapter.userExecutablePath] 使用）。
  @override
  String? userExecutablePath;

  /// 兼容用的 [TmuxCommandExecutor.tmuxPath] getter。
  @override
  String? get tmuxPath => executablePath;
  set tmuxPath(String? value) => executablePath = value;

  final _connectionStateController =
      StreamController<SshConnectionState>.broadcast();

  @override
  Stream<SshConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  /// 在 [exec] / [execPersistent] / [execWithExitCode] 中返回的 fixture。
  /// 按 `command` 前缀唯一匹配。
  Map<String, String> execOutputs = {};

  /// Prefix/substring keyed FIFO responses for polling and refresh scenarios.
  final Map<String, List<String>> execOutputQueues = {};

  /// 供 [execWithExitCode] 使用的退出码 fixture。
  Map<String, int> execExitCodes = {};

  /// 特定命令下 [exec] / [execWithExitCode] 抛出的异常 fixture。
  Map<String, Exception> execExceptions = {};

  /// 记录所有发送的命令。
  final List<String> execCommands = [];
  final List<String> execPersistentCommands = [];
  final List<String> sendKeysCommands = [];
  final List<String> restoreWindowCommands = [];
  final List<List<String>> setWindowRestoreTrapCalls = [];
  final List<String> writtenData = [];
  final List<(int, int)> resizes = [];

  /// SFTP fixture。
  late FakeSftpClient sftpClient = FakeSftpClient();

  /// 测试用的 [TmuxInputTransport]。
  TmuxInputTransport? fakeInputTransport;

  /// [restartInputTransport] 的调用次数。
  int restartInputTransportCount = 0;

  FakeSshClient({this.executablePath = 'tmux', this.userExecutablePath});

  @override
  TmuxInputTransport? get inputTransport => fakeInputTransport;

  @override
  Future<void> restartInputTransport() async {
    restartInputTransportCount++;
  }

  void setConnected(SshConnectionState value) {
    state = value;
    _connectionStateController.add(value);
  }

  @override
  Future<SftpClient> openSftp() async => sftpClient;

  String _normalize(String command) {
    final path = executablePath;
    if (path == null) return command;
    final escaped = RegExp.escape(path);
    return command.replaceAll(RegExp("'$escaped'"), path);
  }

  bool _matches(String command, String key) =>
      command.startsWith(key) ||
      command.contains(key) ||
      _normalize(command).startsWith(key) ||
      _normalize(command).contains(key);

  String _lookupOutput(String command) {
    for (final entry in execOutputQueues.entries) {
      if (_matches(command, entry.key) && entry.value.isNotEmpty) {
        return entry.value.removeAt(0);
      }
    }
    return execOutputs.entries
        .firstWhere(
          (e) => _matches(command, e.key),
          orElse: () => MapEntry('', ''),
        )
        .value;
  }

  int _lookupExitCode(String command) {
    if (execExitCodes.containsKey(command)) return execExitCodes[command]!;
    final normalized = _normalize(command);
    if (execExitCodes.containsKey(normalized)) {
      return execExitCodes[normalized]!;
    }
    for (final entry in execExitCodes.entries) {
      if (_matches(command, entry.key)) return entry.value;
    }
    return 0;
  }

  @override
  Future<String> exec(String command, {Duration? timeout}) async {
    execCommands.add(command);
    for (final e in execExceptions.entries) {
      if (_matches(command, e.key)) {
        throw e.value;
      }
    }
    return _lookupOutput(command);
  }

  Future<String> execPersistent(String command, {Duration? timeout}) async {
    execPersistentCommands.add(command);
    return exec(command, timeout: timeout);
  }

  @override
  Future<CommandResult> execute(CommandRequest request) async {
    // 仅 persistent 请求记录到 execPersistentCommands（便于测试观测）。
    // 其它请求（ephemeral）记录在 execCommands 一侧。
    final usePersistent =
        request.transport == CommandTransportPreference.persistentPreferred ||
        request.transport == CommandTransportPreference.persistentOnly;
    final result = usePersistent
        ? await execPersistentWithExitCode(request.command)
        : await execWithExitCode(request.command);
    return CommandResult(
      stdout: result.stdout,
      stderr: result.stderr,
      exitCode: result.exitCode,
      outputSeparation: CommandOutputSeparation.separated,
      actualTransport: usePersistent
          ? CommandTransport.persistent
          : CommandTransport.ephemeral,
    );
  }

  Future<({String stdout, String stderr, int? exitCode})>
  execPersistentWithExitCode(String command, {Duration? timeout}) async {
    execPersistentCommands.add(command);
    return execWithExitCode(command, timeout: timeout);
  }

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    execCommands.add(command);
    for (final e in execExceptions.entries) {
      if (_matches(command, e.key)) {
        throw e.value;
      }
    }
    final output = _lookupOutput(command);
    final exitCode = _lookupExitCode(command);
    return (stdout: output, stderr: '', exitCode: exitCode);
  }

  @override
  Future<void> sendKeysCommand(String command) async {
    sendKeysCommands.add(command);
  }

  @override
  Future<void> setWindowRestoreTrap(List<String> windowTargets) async {
    setWindowRestoreTrapCalls.add(List.of(windowTargets));
  }

  @override
  Future<void> restoreWindowsNoWait(List<String> targets) async {
    for (final t in targets) {
      restoreWindowCommands.add(TmuxWindowCommands.resizeAuto(t));
    }
  }

  @override
  void write(String data) {
    writtenData.add(data);
  }

  @override
  void writeBytes(Uint8List data) {
    writtenData.add(String.fromCharCodes(data));
  }

  @override
  void resize(int cols, int rows) {
    resizes.add((cols, rows));
  }

  @override
  Future<void> startShell([ShellOptions options = const ShellOptions()]) async {
    // no-op
  }

  @override
  Future<void> disconnect() async {
    setConnected(SshConnectionState.disconnected);
  }

  @override
  Future<void> dispose() async {
    await _connectionStateController.close();
  }

  @override
  void setEventHandlers(SshEvents events) {}

  @override
  void updateEventHandlers({
    void Function(Uint8List data)? onData,
    void Function()? onClose,
    void Function(Object error)? onError,
  }) {}

  @override
  Future<void> restartPersistentShell() async {}
}
