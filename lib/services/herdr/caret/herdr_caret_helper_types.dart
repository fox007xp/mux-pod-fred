// inventory: HERDR-CARET-TYPES-000
/// herdr-caret-helper 的类型集合。
///
/// failure enum / exception / run result / installation / binary loader
/// 定义 typedef / runner interface。把实现（installer / executor /
/// ssh runner）与 interface 分离，snapshot reader 层只依赖
/// 这个 interface。
library;

import 'dart:typed_data';

import '../herdr_models.dart';

/// 读取 helper 二进制（asset → 字节数组）。
typedef HerdrCaretBinaryLoader = Future<Uint8List> Function(String assetPath);

/// 失敗分類。
enum HerdrCaretHelperFailure {
  /// 不支持的环境（非 Linux、未知 arch、没有 API socket）。
  unsupported,

  /// Herdr serverProtocol 不是 17/20。
  unsupportedProtocol,

  /// SSH 执行本身失败（断连、无法执行基本命令等）。
  connectFailed,

  /// SFTP 的 open / mkdir / upload / rename 失败。
  uploadFailed,

  /// helper 二进制的 sha256/size 不一致（bundle 内与 upload 后都检查）。
  hashMismatch,

  /// helper / chmod 非零退出。
  execFailed,

  /// helper 执行超时。
  timeout,

  /// helper 输出不是单行 JSON，或参数值非法。
  invalidOutput,
}

/// helper 通过 stderr 的 `{"error":"<kind>"}`（helper 通用的失败分类）
/// 返回的种类（herdr OSC 8 超链接实验功能）。
///
/// 与 [HerdrCaretHelperFailure]（Dart 侧的粗分类，非 0 退出仍保持
/// [HerdrCaretHelperFailure.execFailed] 不变）分开，
/// 作为 [HerdrCaretHelperException.helperErrorKind] 并行保存。
/// 只在调用方需要更细的种类时使用，例如 `scrollback-links` 的 `busy`
/// （用于判定是否重试）。
enum HerdrHelperErrorKind {
  usageError,
  connectFailed,
  ioError,
  timeout,
  welcomeRejected,
  protocolError,
  decodeError,
  renderRejected,
  attachRejected,
  busy,
  unsupportedScroll,

  /// 无法通过 `--api-socket` 读到真实 pty 尺寸（winsize）。
  ///
  /// 只有 **scrollback-links 的 protocol 17/20** 才会出现该 kind
  /// （helper 侧 `resolve_size_fail_closed`，fail-closed。
  /// 不会在 attach 前用推测尺寸继续）。此时 helper
  /// 不回退到 `--cols`/`--rows`，也不 attach，直接把整个执行
  /// 中断（Rust 侧：`scrollback.rs` 的
  /// `resolve_size_fail_closed`）。
  ///
  /// hyperlinks（全部 protocol）与 scrollback-links 的 protocol 22
  /// 是 fail-open（`resolve_dimensions` / `resolve_size_fail_open`），
  /// 读不到时不报该 kind，而是静默回退到 `--cols`/`--rows`
  /// 并继续（调用方看不到错误）。
  winsizeUnavailable;

  /// helper 的 stderr JSON `error` 字段的字符串表示。
  String get wireName => switch (this) {
    HerdrHelperErrorKind.usageError => 'usage_error',
    HerdrHelperErrorKind.connectFailed => 'connect_failed',
    HerdrHelperErrorKind.ioError => 'io_error',
    HerdrHelperErrorKind.timeout => 'timeout',
    HerdrHelperErrorKind.welcomeRejected => 'welcome_rejected',
    HerdrHelperErrorKind.protocolError => 'protocol_error',
    HerdrHelperErrorKind.decodeError => 'decode_error',
    HerdrHelperErrorKind.renderRejected => 'render_rejected',
    HerdrHelperErrorKind.attachRejected => 'attach_rejected',
    HerdrHelperErrorKind.busy => 'busy',
    HerdrHelperErrorKind.unsupportedScroll => 'unsupported_scroll',
    HerdrHelperErrorKind.winsizeUnavailable => 'winsize_unavailable',
  };

  /// 从 [wireName] 反查。未知字符串返回 null（不采用）。
  static HerdrHelperErrorKind? fromWireName(String name) {
    for (final kind in HerdrHelperErrorKind.values) {
      if (kind.wireName == name) return kind;
    }
    return null;
  }
}

/// helper 执行失败。
class HerdrCaretHelperException implements Exception {
  final HerdrCaretHelperFailure failure;
  final String message;

  /// 原始异常（可选。不要包含敏感信息）。
  final Object? cause;

  /// 从 helper 的 stderr JSON 抽取的种类（仅在能抽取时非 null。
  /// 不保留 stderr 正文本身）。
  final HerdrHelperErrorKind? helperErrorKind;

  const HerdrCaretHelperException(
    this.failure,
    this.message, [
    this.cause,
    this.helperErrorKind,
  ]);

  @override
  String toString() => 'HerdrCaretHelperException(${failure.name}): $message';
}

/// helper 单次执行的结果。
class HerdrCaretHelperRunResult {
  /// helper 写到 stdout 的单行 JSON（最大 64KB）。
  final String stdout;

  /// 部署到的远端绝对路径。
  final String remotePath;

  const HerdrCaretHelperRunResult({
    required this.stdout,
    required this.remotePath,
  });

  @override
  String toString() =>
      'HerdrCaretHelperRunResult(remotePath=$remotePath, '
      'stdout=${stdout.length} chars)';
}

/// 已部署 helper 的信息。
class HerdrCaretInstallation {
  final String remotePath;
  final String sha256;

  const HerdrCaretInstallation({
    required this.remotePath,
    required this.sha256,
  });
}

/// 由 snapshot reader（Phase 4）注入的 helper 执行抽象。
///
/// 测试中对该 interface 做 fake。
abstract interface class HerdrCaretHelperRunner {
  /// 依据 [status] 的 protocol / socket，用一次 helper 执行获取 [paneId] 的
  /// 光标 snapshot。
  ///
  /// 失败时抛出 [HerdrCaretHelperException]。
  Future<HerdrCaretHelperRunResult> run({
    required HerdrStatus status,
    required String paneId,
    required int cols,
    required int rows,
    Duration? timeout,
  });
}
