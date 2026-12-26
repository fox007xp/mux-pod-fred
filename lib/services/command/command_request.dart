/// 命令执行的统一契约（传输方式、输出要求与超时时间）。
///
/// 将原先由 `BackendAdapter` 的 `exec` / `execPersistent` / `execWithExitCode` /
/// `execPersistentWithExitCode` 笛卡尔积式方法表达的执行方式与输出要求，
/// 在请求类型中显式声明（Codex 架构评审，针对 bug2 的根本设计）。
library;

/// 命令执行的传输方式与回退策略。
enum CommandTransportPreference {
  /// 每次都使用独立通道（临时 SSH exec）。需要 stdout/stderr 分离时也使用。
  ephemeralOnly,

  /// 优先使用持久 shell；不可用时（shell 未启动、竞争、shell 报错）
  /// 回退到临时 exec。对应原有 `execPersistent*` 方法。
  persistentPreferred,

  /// 只允许使用持久 shell。不可用时直接抛异常。
  persistentOnly,
}

/// 调用方需要的输出能力。
enum CommandOutputRequirement {
  /// 只需要标准输出，允许缺少退出码。
  outputOnly,

  /// 需要退出码，不要求分离 stderr。
  exitCode,

  /// 需要分离 stdout 与 stderr。
  separatedOutput,
}

/// 命令执行请求。
final class CommandRequest {
  /// 要执行的命令字符串。
  final String command;

  /// 传输方式与回退策略。
  final CommandTransportPreference transport;

  /// 所需的输出能力。
  final CommandOutputRequirement output;

  /// 整个执行过程的总截止时间（为 null 时使用传输层默认值）。
  ///
  /// timeout 指「将命令写入传输通道后，等待结果完成的最长时间」。
  /// 它是包含 fallback / retry 在内的整个 `execute()` 截止时间，
  /// 重试时继承剩余时间。超时后不会自动换另一种传输方式重跑命令
  /// （因执行结果未知，避免 mutation 被重复执行）。
  final Duration? timeout;

  const CommandRequest({
    required this.command,
    this.transport = CommandTransportPreference.ephemeralOnly,
    this.output = CommandOutputRequirement.outputOnly,
    this.timeout,
  });

  /// 校验执行方式与输出要求的组合是否合法。
  ///
  /// - `persistentOnly + separatedOutput`：持久 shell（PTY）无法
  /// 分离 stdout / stderr，因此拒绝该组合。
  /// - `persistentPreferred + separatedOutput`：一开始就路由到临时 exec，
  /// （无需先尝试持久 shell 再回退）。
  bool get isValid =>
      !(transport == CommandTransportPreference.persistentOnly &&
          output == CommandOutputRequirement.separatedOutput);

  @override
  String toString() =>
      'CommandRequest($command, transport=$transport, output=$output'
      '${timeout != null ? ', timeout=$timeout' : ''})';
}
