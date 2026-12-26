// inventory: HERDR-CARET-MANAGER-000
/// 负责把 herdr-caret-helper 部署到 SSH 主机（content-addressed cache）并
/// 执行一次（获取 snapshot）的 runner interface 实现的编排器。
///
/// 处理流程（Phase 3 约定）:
/// 1. HerdrStatus.serverProtocol 不在 allow-list（[kHerdrCaretSupportedProtocols]。
///    当前支持的 protocol 为 17/20/22）中则不执行（unsupportedProtocol）。
/// 2. 按与 `derive_client_socket_from_api_socket` 相同的规则把 HerdrStatus.socket
///    推导为 `*-client.sock`（为 null 则 unsupported）。
/// 3. paneId / frame size 的格式校验（不合法为 invalidOutput）。
/// 4. 委托 installer 部署 helper（按 connection 缓存、sha256sum
///    校验、SFTP upload、chmod 属于 installer 的职责）。
/// 5. 让 executor 执行一次 helper，返回 stdout
///    （超过最大 64KB 即截断）。
///
/// 本类只做校验与顺序控制，install 委托给 [HerdrCaretInstaller]、
/// 执行委托给 [HerdrCaretHelperExecutor]、SSH 执行基础设施委托给
/// [HerdrCaretSshRunner]。installer 默认与 Manager 按 1:1 创建，SshClient
/// 替换时 memo 也会通过 `_ssh` identity 自动跟随（不要把按连接
/// 理解成「按实例」，只是防止对同一实例重复 install）。调用方
/// 传入已有 installer 时则共享它
/// （herdr OSC 8 超链接实验功能: caret 与两种链接读取
/// 共用 1 个实例，部署确认的 SSH 执行不会按功能重复）。
///
/// 安全规则（L1）: 不要把 socket path、pane 正文、helper 输出中未校验的内容
/// 写进异常消息或日志。只传达失败分类。
library;

import 'package:flutter/foundation.dart';

import '../../sftp/sftp_service.dart';
import '../../ssh/ssh_client.dart';
import '../herdr_models.dart';
import '../herdr_version.dart';
import 'herdr_caret_helper_executor.dart';
import 'herdr_caret_helper_installer.dart';
import 'herdr_caret_helper_manifest.dart';
import 'herdr_caret_helper_types.dart';
import 'herdr_caret_shell_args.dart';
import 'herdr_caret_ssh.dart';

export 'herdr_caret_helper_types.dart';

/// 通过 SSH/SFTP 部署并执行 helper 的 manager。
///
/// 测试中替换 [SshClient]（[FakeSshClient]）、[SftpClient]、
/// [HerdrCaretBinaryLoader] 来验证行为。
class HerdrCaretHelperManager implements HerdrCaretHelperRunner {
  /// helper stdout 的最大长度（超出部分截断）。
  static const int maxStdoutBytes = HerdrCaretHelperExecutor.maxStdoutBytes;

  /// 默认的 helper 执行超时。
  static const Duration defaultRunTimeout = Duration(milliseconds: 1000);

  late final HerdrCaretSshRunner _sshRunner;
  late final HerdrCaretInstaller _installer;
  late final HerdrCaretHelperExecutor _executor;

  /// [installer] 非 null 时使用它（此时 [binaryLoader] / [sftpService]
  /// 被忽略，因为调用方已经用它们构建好 installer）。
  /// 为 null（默认）时仍像现在一样在内部创建。
  HerdrCaretHelperManager({
    required SshClient ssh,
    required HerdrCaretHelperManifest manifest,
    HerdrCaretBinaryLoader? binaryLoader,
    SftpService? sftpService,
    HerdrCaretInstaller? installer,
  }) {
    _sshRunner = HerdrCaretSshRunner(ssh);
    _installer =
        installer ??
        HerdrCaretInstaller(
          ssh: ssh,
          manifest: manifest,
          sshRunner: _sshRunner,
          binaryLoader: binaryLoader ?? HerdrCaretInstaller.rootBundleLoad,
          sftpService: sftpService ?? SftpService(),
        );
    _executor = HerdrCaretHelperExecutor(
      sshRunner: _sshRunner,
      manifest: manifest,
    );
  }

  /// 已构建的 installer（外部注入时原样使用，未指定时为内部创建的
  /// 实例）。为了共享给其他 manager（hyperlinks、scrollback-links）
  /// 而公开。
  HerdrCaretInstaller get installer => _installer;

  @override
  Future<HerdrCaretHelperRunResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    Duration? timeout,
  }) async {
    final execTimeout = timeout ?? defaultRunTimeout;

    // protocol 在执行 helper 之前判定（不在 allow-list 内则不部署、不执行。
    // 当前支持的 protocol 为 17/20/22）。
    if (!isHerdrCaretProtocolSupported(status.serverProtocol)) {
      _fail(
        HerdrCaretHelperFailure.unsupportedProtocol,
        'Server protocol ${status.serverProtocol} is not supported',
      );
    }

    // 没有 API socket 时视为不支持。
    final apiSocket = status.socket;
    if (apiSocket == null || apiSocket.trim().isEmpty) {
      _fail(
        HerdrCaretHelperFailure.unsupported,
        'Herdr API socket is unavailable',
      );
    }

    // 只有通过校验的 pane ID 才会传给 shell 参数。
    if (!HerdrCaretShellArgs.isValidPaneId(paneId)) {
      _fail(HerdrCaretHelperFailure.invalidOutput, 'Invalid pane id format');
    }
    if (cols < 0 || cols > 0xFFFF || rows < 0 || rows > 0xFFFF) {
      _fail(HerdrCaretHelperFailure.invalidOutput, 'Invalid frame size');
    }

    final clientSocket = HerdrCaretShellArgs.deriveClientSocket(apiSocket);
    final installation = await _installer.ensureInstalled(execTimeout);
    final stdout = await _executor.runHelper(
      installation,
      clientSocket: clientSocket,
      paneId: paneId,
      cols: cols,
      rows: rows,
      protocol: status.serverProtocol,
      timeout: execTimeout,
    );
    return HerdrCaretHelperRunResult(
      stdout: stdout,
      remotePath: installation.remotePath,
    );
  }

  Never _fail(
    HerdrCaretHelperFailure failure,
    String message, [
    Object? cause,
  ]) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] ${failure.name}: $message');
    }
    throw HerdrCaretHelperException(failure, message, cause);
  }
}
