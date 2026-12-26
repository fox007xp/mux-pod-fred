library;

import '../backend/backend_adapter.dart';

export '../backend/backend_adapter.dart';

/// tmux 输入 shell、backend transport 的可恢复失败。
///
/// 发生在 [TmuxInputTransport.sendNoWait] 等处，让调用方能判断是否重启
/// 或回退到 exec。
class TmuxTransportException extends BackendTransportException {
  TmuxTransportException(super.message, [super.cause]);

  @override
  String toString() => 'TmuxTransportException: $message';
}

/// tmux 层需要 SSH 层提供的输入 shell 能力。
///
/// 为了不把持久 shell（persistent shell）的具体类型暴露给 tmux 层而定义的
/// backend-neutral 最小接口。
abstract interface class TmuxInputTransport implements BackendInputTransport {
  /// 输入 shell 是否已启动。
  @override
  bool get isStarted;

  /// 不等待输出，直接发送 [data]。
  ///
  /// 无法发送时抛出 [TmuxTransportException]。
  @override
  void sendNoWait(String data);
}

/// tmux 层要求 SSH 层提供的 backend-neutral transport 能力。
///
/// [SshClient] 实现 [BackendAdapter]，tmux 层依赖的是
/// [TmuxBackend] / [BackendAdapter] 抽象，而不是 [SshClient] 具体类型。
///
/// [TmuxBackend] 是 [BackendAdapter] 的兼容名（alias）。
typedef TmuxBackend = BackendAdapter;
