/// 在远端 SSH 上执行 herdr-caret-helper `hyperlinks` 子命令并校验输出
/// JSON（类型、尺寸、坐标范围与上限）的 manager。
///
/// 处理流程（herdr OSC 8 超链接实验功能）：
/// 1. 若 HerdrStatus.serverProtocol 不在 allow-list 内（[isHerdrHyperlinkProtocolSupported]，
///    当前支持的 protocol 为 17/20/22）则不执行（unsupportedProtocol）。
/// 2. 按与 caret 相同的规则把 HerdrStatus.socket 推导为 `*-client.sock`
///    （为 null 则 unsupported）。
/// 3. 校验 paneId / frame size 格式（非法则 invalidOutput）。
/// 4. 通过 installer 确保 helper 已部署（与 caret 共享时由调用方注入既有 installer）。
/// 5. 让 executor 用 `hyperlinks` 子命令执行一次，取得 stdout（最大 64KB 截断）。
/// 6. 对 stdout 做严格的类型/尺寸/范围校验并转换为 domain 类型 [PaneHyperlinks]
///    （不创建类似 [HerdrCaretSnapshot] 那样的 herdr 专属中间类型，因为 [PaneHyperlinks]
///    本身就没有 paneId/protocolVersion，也不需要中间类型的附加信息）。
///
/// 与 caret 的 manager/snapshot 分层不同，本 manager 把「helper 管理」与「JSON 校验」
/// 合并为同一个公开契约。[run] 失败时统一抛出 [HerdrCaretHelperException] 一种异常
/// （内部 JSON 校验抛出的 [FormatException] 会转换为 [invalidOutput] 后重新抛出，不外泄）。
/// 调用方（reader）只需捕获这一种异常。
///
/// 安全规则：不把 socket path、pane 正文、未校验的 helper 输出内容写进异常消息或日志，
/// 只传递失败分类。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../backend/domain/pane_frame_reader.dart';
import '../../sftp/sftp_service.dart';
import '../../ssh/ssh_client.dart';
import '../herdr_models.dart';
import '../herdr_version.dart';
import '../caret/herdr_caret_helper_executor.dart';
import '../caret/herdr_caret_helper_installer.dart';
import '../caret/herdr_caret_helper_manifest.dart';
import '../caret/herdr_caret_helper_types.dart';
import '../caret/herdr_caret_shell_args.dart';
import '../caret/herdr_caret_ssh.dart';
import 'herdr_hyperlink_json.dart';

/// helper `hyperlinks` 执行抽象（由 reader 注入，也是 fake 替换的目标，
/// 类型与 [HerdrCaretHelperRunner] 相同）。
abstract interface class HerdrHyperlinkHelperRunner {
  /// 根据 [status] 的 protocol / socket，通过一次 helper 执行获取 [paneId] 的视口链接。
  ///
  /// 失败时抛出 [HerdrCaretHelperException]（[FormatException] 不会外泄）。
  Future<PaneHyperlinks> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    Duration? timeout,
  });
}

/// 通过 SSH/SFTP 部署、执行并校验 `hyperlinks` 的 manager。
class HerdrHyperlinkHelperManager implements HerdrHyperlinkHelperRunner {
  /// 默认 helper 执行超时（普通显示模式，与 caret 相同）。
  static const Duration defaultRunTimeout = Duration(milliseconds: 1000);

  /// 默认的 `--max-output-bytes`。
  static const int defaultMaxOutputBytes = 60000;

  late final HerdrCaretSshRunner _sshRunner;
  late final HerdrCaretInstaller _installer;
  late final HerdrCaretHelperExecutor _executor;

  /// [installer] 非 null 时直接使用它（与 caret 共享，避免重复执行 SSH 部署确认）；
  /// 为 null（默认）时在内部创建。
  HerdrHyperlinkHelperManager({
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

  /// 已构建的 installer（外部注入则原样返回，未指定则返回内部创建的实例）。
  /// 公开出来供其它 manager（caret、scrollback-links）共享。
  HerdrCaretInstaller get installer => _installer;

  @override
  Future<PaneHyperlinks> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    Duration? timeout,
  }) async {
    final execTimeout = timeout ?? defaultRunTimeout;

    // protocol 在 helper 执行前判定（不在 allow-list 内则不部署也不执行）。
    if (!isHerdrHyperlinkProtocolSupported(status.serverProtocol)) {
      _fail(
        HerdrCaretHelperFailure.unsupportedProtocol,
        'Server protocol ${status.serverProtocol} is not supported',
      );
    }

    final apiSocket = status.socket;
    if (apiSocket == null || apiSocket.trim().isEmpty) {
      _fail(
        HerdrCaretHelperFailure.unsupported,
        'Herdr API socket is unavailable',
      );
    }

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
      subcommand: HerdrCaretHelperSubcommand.hyperlinks,
      // // --api-socket 传入时 helper 按真实 pty 尺寸渲染，读不到则回退 --cols/--rows。
      //       // apiSocket 上方已做空值检查，此处恒非 null。
      apiSocket: apiSocket,
      clientSocket: clientSocket,
      paneId: paneId,
      cols: cols,
      rows: rows,
      protocol: status.serverProtocol,
      timeout: execTimeout,
      postTimeoutArgs: [
        ('--max-output-bytes', defaultMaxOutputBytes.toString()),
      ],
    );

    try {
      return _parseHyperlinksJson(
        stdout,
        expectedPaneId: paneId,
        expectedProtocol: status.serverProtocol,
      );
    } on FormatException catch (e) {
      _fail(HerdrCaretHelperFailure.invalidOutput, e.message, e);
    }
  }

  /// 手工校验 helper 返回的单行 JSON 并转换为 [PaneHyperlinks]。
  ///
  /// 校验失败（JSON 损坏、坐标越界、protocol 非法、pane 不匹配、
  /// fingerprint 格式错误）抛出 [FormatException]（不做 clamp；
  /// 由 [run] 捕获并转换为 [HerdrCaretHelperException]）。
  ///
  /// [expectedProtocol] 是请求时的 `status.serverProtocol`。除响应的
  /// `protocolVersion` 必须在 allow-list 内外，还确认它与该值一致
  /// （拒绝过期响应或来自其它 herdr 实例的响应）。
  PaneHyperlinks _parseHyperlinksJson(
    String json, {
    required String expectedPaneId,
    required int expectedProtocol,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      // // jsonDecode 的 FormatException.message 可能包含输入片段（stdout 原文），
      //       // 因此不原样向外传递。
      throw const FormatException('Helper output is not valid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Helper output is not a JSON object');
    }

    final paneId = decoded['paneId'];
    if (paneId is! String || !HerdrCaretShellArgs.isValidPaneId(paneId)) {
      throw const FormatException('Invalid paneId in helper output');
    }
    if (paneId != expectedPaneId) {
      throw const FormatException('Pane id mismatch in helper output');
    }

    // // [expectedProtocol]（即请求的 status.serverProtocol）在 run() 开头已确认
    //     // 在 allow-list 内，因此只要比对一致即可同时满足「在 allow-list 内且与请求一致」。
    final protocolVersion = decoded['protocolVersion'];
    if (protocolVersion is! int || protocolVersion != expectedProtocol) {
      throw const FormatException('protocolVersion mismatch in helper output');
    }

    // // frameWidth/frameHeight/truncated/links/rowHashes 的校验与
    //     // hyperlinks/scrollback-links 共用（herdr_hyperlink_json.dart）。
    return parseHyperlinkFields(decoded);
  }

  Never _fail(
    HerdrCaretHelperFailure failure,
    String message, [
    Object? cause,
  ]) {
    if (kDebugMode) {
      debugPrint('[herdr-hyperlink] ${failure.name}: $message');
    }
    throw HerdrCaretHelperException(failure, message, cause);
  }
}
