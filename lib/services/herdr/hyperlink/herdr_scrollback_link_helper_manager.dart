/// 负责向 SSH 目标执行 herdr-caret-helper 的 `scrollback-links` 子命令，
/// 并校验输出 JSON 的 manager（herdr OSC 8 超链接实验功能）。
///
/// 处理流程：
/// 1. HerdrStatus.serverProtocol 不在 allow-list（[isHerdrScrollbackLinkProtocolSupported]，
///    当前支持的 protocol 为 17/20/22）内时不执行（unsupportedProtocol）。
/// 2. [offsetsFromBottom] 为 1..3 个（`--window` 的上限）。超出范围时
///    在执行前报 invalidOutput。
/// 3. socket 推导与 paneId/cols 校验的规则同 [HerdrHyperlinkHelperManager]。
///    規則。
/// 4. 请求 installer 部署 helper（若与 caret、hyperlinks 共用，
///    由调用方注入既有 installer）。
/// 5. 让 executor 用 `scrollback-links` 子命令执行一次。helper
///    专用 timeout（默认 1500ms）与 SSH 执行 timeout（默认 3200ms）分开
///    传入。
/// 6. 手工校验 stdout 并转换为 [ScrollbackLinksResult]。每个窗口的
///    `frameWidth`/`frameHeight`/`truncated`/`links`/`rowHashes` 校验
///    与 [HerdrHyperlinkHelperManager] 共用（`herdr_hyperlink_json.dart`）。
///
/// [run] 失败时必定 throw [HerdrCaretHelperException]（不返回 null，
/// 与 `HerdrHyperlinkHelperManager` 同一约定）。
/// `HerdrScrollbackLinkReader.fetch` 会 catch 它并转成 best-effort（null）。
/// `busy`（获取锁失败）可通过
/// [HerdrCaretHelperException.helperErrorKind] 判别
/// （executor 侧已统一处理）。
///
/// 安全规则：不要把 socket path、pane 正文、helper 输出中未校验的内容
/// 写进异常消息或日志。只传达失败分类。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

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

/// `scrollback-links` 的 `restore` 字段。
///
/// MuxPod 只把它用于 debug 日志的分类（不用于显示与输入分支）。
enum ScrollbackLinkRestore {
  /// 原本在底部，并已确认回到底部。
  exact,

  /// 以 best-effort 方式回到底部。
  approximate,

  /// 往返期间因 PC 侧输入等已回到底部，因此没有移动。
  skippedReset,

  /// 回到底部的操作失败或超时。
  failed;

  static ScrollbackLinkRestore? fromWireName(String name) => switch (name) {
    'exact' => ScrollbackLinkRestore.exact,
    'approximate' => ScrollbackLinkRestore.approximate,
    'skipped_reset' => ScrollbackLinkRestore.skippedReset,
    'failed' => ScrollbackLinkRestore.failed,
    _ => null,
  };
}

/// `scrollback-links` 单个窗口的结果。
final class ScrollbackLinkWindow {
  /// 请求的 offset from bottom（`--window` 的值）。
  final int requestedOffset;

  /// 实际观测到的 offset from bottom（来自 `pane.get`，大于等于 0）。
  final int actualOffset;

  /// 窗口内容（frameWidth/frameHeight/links/rowFingerprints/truncated）。
  /// 与 `hyperlinks` 的输出结构相同，因此直接嵌套已校验的
  /// [PaneHyperlinks]。
  final PaneHyperlinks hyperlinks;

  const ScrollbackLinkWindow({
    required this.requestedOffset,
    required this.actualOffset,
    required this.hyperlinks,
  });

  @override
  String toString() =>
      'ScrollbackLinkWindow(requested=$requestedOffset, '
      'actual=$actualOffset, $hyperlinks)';
}

/// `scrollback-links` 单次执行的结果。
final class ScrollbackLinksResult {
  final List<ScrollbackLinkWindow> windows;
  final ScrollbackLinkRestore restore;

  const ScrollbackLinksResult({required this.windows, required this.restore});

  @override
  String toString() =>
      'ScrollbackLinksResult(${windows.length} windows, '
      'restore=${restore.name})';
}

/// helper `scrollback-links` 执行的抽象（供 `HerdrScrollbackLinkReader`
/// 注入与 fake）。
abstract interface class HerdrScrollbackLinkHelperRunner {
  /// 依据 [status] 的 protocol / socket，用一次 helper 执行获取 [paneId] 的
  /// 滚动回溯窗口（[offsetsFromBottom]，1..3 个）的链接。
  ///
  /// 失败时抛出 [HerdrCaretHelperException]（不返回 null）。
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  });
}

/// 经 SSH/SFTP 部署、执行并校验 `scrollback-links` 的 manager。
class HerdrScrollbackLinkHelperManager
    implements HerdrScrollbackLinkHelperRunner {
  /// 默认的 SSH 执行超时（要长于 helper 的获取 1500ms + 还原 700ms
  /// 之和）。
  static const Duration defaultRunTimeout = Duration(milliseconds: 3200);

  /// 默认的 helper `--timeout-ms`（仅获取用）。
  static const Duration defaultHelperTimeout = Duration(milliseconds: 1500);

  /// 默认的 `--restore-budget-ms`（仅还原用的额外时间）。
  static const int defaultRestoreBudgetMs = 700;

  /// 默认的 `--max-output-bytes`。
  static const int defaultMaxOutputBytes = 60000;

  /// `--window` 的最大个数。
  static const int maxWindowCount = 3;

  late final HerdrCaretSshRunner _sshRunner;
  late final HerdrCaretInstaller _installer;
  late final HerdrCaretHelperExecutor _executor;

  /// [installer] 非 null 时使用它（与 caret、hyperlinks 共用，
  /// 避免每个功能重复做部署确认的 SSH 执行）。null（默认）时内部创建。
  HerdrScrollbackLinkHelperManager({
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

  /// 已构建的 installer（公开出来供其他 manager 共用）。
  HerdrCaretInstaller get installer => _installer;

  @override
  Future<ScrollbackLinksResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required List<int> offsetsFromBottom,
    Duration? timeout,
  }) async {
    final execTimeout = timeout ?? defaultRunTimeout;

    if (!isHerdrScrollbackLinkProtocolSupported(status.serverProtocol)) {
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
    if (cols < 0 || cols > 0xFFFF) {
      _fail(HerdrCaretHelperFailure.invalidOutput, 'Invalid frame size');
    }
    if (offsetsFromBottom.isEmpty ||
        offsetsFromBottom.length > maxWindowCount) {
      // --window 限制为 1..3 个。执行前先拒绝。
      _fail(
        HerdrCaretHelperFailure.invalidOutput,
        'offsetsFromBottom must have 1..$maxWindowCount entries',
      );
    }
    for (final offset in offsetsFromBottom) {
      if (offset < 0) {
        _fail(
          HerdrCaretHelperFailure.invalidOutput,
          'offsetsFromBottom entries must be >= 0',
        );
      }
    }

    final clientSocket = HerdrCaretShellArgs.deriveClientSocket(apiSocket);
    final installation = await _installer.ensureInstalled(execTimeout);
    // lock-dir 使用 sha256 目录的父目录
    // （`${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret/locks/`）。
    // remotePath 形如 `<herdr-caret 根>/<sha256>/herdr-caret-helper`，
    // 因此取两次 dirname 得到 sha256 目录的父目录（herdr-caret 根），
    // 这样即使 MuxPod 终端的版本（sha256）不同，传入的 --lock-dir 也相同，
    // 对同一 pane 的互斥依然生效。
    final herdrCaretRoot = p.posix.dirname(
      p.posix.dirname(installation.remotePath),
    );
    final lockDir = p.posix.join(herdrCaretRoot, 'locks');

    final stdout = await _executor.runHelper(
      installation,
      subcommand: HerdrCaretHelperSubcommand.scrollbackLinks,
      apiSocket: apiSocket,
      clientSocket: clientSocket,
      paneId: paneId,
      cols: cols,
      protocol: status.serverProtocol,
      timeout: execTimeout,
      helperTimeout: defaultHelperTimeout,
      preTimeoutArgs: [
        for (final offset in offsetsFromBottom) ('--window', offset.toString()),
      ],
      postTimeoutArgs: [
        ('--restore-budget-ms', defaultRestoreBudgetMs.toString()),
        ('--max-output-bytes', defaultMaxOutputBytes.toString()),
        ('--lock-dir', lockDir),
      ],
    );

    try {
      return _parseScrollbackLinksJson(
        stdout,
        expectedPaneId: paneId,
        expectedProtocol: status.serverProtocol,
        expectedOffsets: offsetsFromBottom,
      );
    } on FormatException catch (e) {
      _fail(HerdrCaretHelperFailure.invalidOutput, e.message, e);
    }
  }

  ScrollbackLinksResult _parseScrollbackLinksJson(
    String json, {
    required String expectedPaneId,
    required int expectedProtocol,
    required List<int> expectedOffsets,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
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

    final protocolVersion = decoded['protocolVersion'];
    if (protocolVersion is! int || protocolVersion != expectedProtocol) {
      throw const FormatException('protocolVersion mismatch in helper output');
    }

    final restoreRaw = decoded['restore'];
    final restore = restoreRaw is String
        ? ScrollbackLinkRestore.fromWireName(restoreRaw)
        : null;
    if (restore == null) {
      throw const FormatException('Invalid restore in helper output');
    }

    final windowsRaw = decoded['windows'];
    if (windowsRaw is! List) {
      throw const FormatException('windows must be an array');
    }
    if (windowsRaw.length != expectedOffsets.length) {
      // 请求的窗口数与响应的窗口数不一致。
      throw const FormatException('windows count mismatch');
    }

    final windows = List<ScrollbackLinkWindow>.unmodifiable(
      List.generate(
        windowsRaw.length,
        (i) => _parseWindow(windowsRaw[i], expectedOffsets[i]),
      ),
    );

    return ScrollbackLinksResult(windows: windows, restore: restore);
  }

  ScrollbackLinkWindow _parseWindow(Object? entry, int expectedOffset) {
    if (entry is! Map<String, dynamic>) {
      throw const FormatException('windows entry must be an object');
    }
    final requestedOffset = entry['requestedOffset'];
    if (requestedOffset is! int || requestedOffset != expectedOffset) {
      // 与请求的顺序或值不一致。
      throw const FormatException('requestedOffset mismatch');
    }
    final actualOffset = entry['actualOffset'];
    if (actualOffset is! int || actualOffset < 0) {
      throw const FormatException('actualOffset must be >= 0');
    }
    final hyperlinks = parseHyperlinkFields(entry);
    return ScrollbackLinkWindow(
      requestedOffset: requestedOffset,
      actualOffset: actualOffset,
      hyperlinks: hyperlinks,
    );
  }

  Never _fail(
    HerdrCaretHelperFailure failure,
    String message, [
    Object? cause,
  ]) {
    if (kDebugMode) {
      debugPrint('[herdr-scrollback-link] ${failure.name}: $message');
    }
    throw HerdrCaretHelperException(failure, message, cause);
  }
}
