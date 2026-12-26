import '../../../helpers/fake_ssh_client.dart';

/// herdr adapter 测试共用的 fake 派生类（从原文件逐字提取
/// 并把 private 改名为 public）。
/// 返回 stderr 的 [FakeSshClient] 桩。
class FakeSshClientWithStderr extends FakeSshClient {
  final String stderr;
  FakeSshClientWithStderr(this.stderr);

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    execCommands.add(command);
    return (stdout: '', stderr: stderr, exitCode: 0);
  }
}

/// 以 exitCode null、无输出返回的 [FakeSshClient] 桩。
///
/// 模拟 SSH exec 通道既不返回退出码也不返回输出就关闭（SSH 断开、transport 层
/// 异常）的场景。真机上曾以 `herdr command failed (exit code: null)` 的形式
/// 被误吞成“No herdr pane found”的路径（TERM-HERDR 诊断）。
class FakeSshClientNullExit extends FakeSshClient {
  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    execCommands.add(command);
    return (stdout: '', stderr: '', exitCode: null);
  }
}

/// exitCode 为 null 但仍返回 stdout 的 [FakeSshClient] 桩。
///
/// 模拟已得到输出但只缺退出码的场景（dartssh2 的 exit-status
/// 缺失），验证 stdout 会被当作成功返回。
class FakeSshClientNullExitWithOutput extends FakeSshClient {
  final String output;
  FakeSshClientNullExitWithOutput(this.output);

  @override
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  }) async {
    execCommands.add(command);
    return (stdout: output, stderr: '', exitCode: null);
  }
}
