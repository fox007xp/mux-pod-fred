import '../command/command_executor.dart';

/// 后端输入传输的可恢复失败。
///
/// 在 [BackendInputTransport.sendNoWait] 等处抛出，供调用方用于重启或
/// 使调用方能判断是否走了 exec 回退。
class BackendTransportException implements Exception {
  /// 错误提示消息
  final String message;

  /// 原始异常对象（可选）
  final Object? cause;

  BackendTransportException(this.message, [this.cause]);

  @override
  String toString() => 'BackendTransportException: $message';
}

/// backend 层需要从 SSH 层获得的输入 shell 能力。
///
/// 用于在 backend 层屏蔽持久 shell 具体实现类的
/// 通用且最小化的接口。
abstract interface class BackendInputTransport {
  /// 入力shell 是否已启动。
  bool get isStarted;

  /// 发送 [data] 且不等待输出返回。
  ///
  /// 无法发送时抛出 [BackendTransportException]。
  void sendNoWait(String data);
}

/// 与 backend 无关的传输能力。
///
/// [SshClient] 作为 [BackendAdapter]（兼容名 [TmuxBackend]）实现此接口，
/// 来实现。backend 层依赖此抽象接口而非具体类型。
///
/// 实现 [CommandExecutor]，命令执行统一经由 [CommandRequest] / [CommandResult]
/// 的基础上进行（Codex 根因设计评审，针对 Bug 2 根治）。
abstract interface class BackendAdapter implements CommandExecutor {
  /// 当前是否处于已连接状态。
  bool get isConnected;

  /// 写入数据。
  void write(String data);

  /// 用户在连接配置中指定的可执行文件路径。
  String? get userExecutablePath;

  /// 专用于发送输入的持久 shell。
  BackendInputTransport? get inputTransport;

  /// 重启输入专用 shell。
  Future<void> restartInputTransport();

  /// 输入 shell 重启时触发的回调。
  void Function()? get onInputTransportRebooted;
  set onInputTransportRebooted(void Function()? value);
}
