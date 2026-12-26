// inventory: HERDR-CARET-INSTALL-000
/// 负责在远端部署 herdr-caret-helper（按内容寻址的缓存目录）。
///
/// 处理流程（Phase 3 契约，安装部分）：
/// 1. 通过临时 SSH 获取 `uname -s` / `uname -m`，从 manifest 选出对应平台
///   （非 Linux 或未知架构视为不支持）。
/// 2. 从 assets 读取 helper 二进制并校验 sha256 与大小。
/// 3. 若目标目录 `${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret/<sha256>/`
///    已存在文件，用 `sha256sum` 比对，一致则跳过上传。
/// 4. 不一致或不存在时：SFTP 上传到临时文件名 → 再次校验 sha256/大小 →
///    rename 到正式名 → `chmod 0700`。
///
/// 仅安装动作按 connection 维度做 memoize（避免同一连接重复部署）。**memo 的键是
/// SshClient 实例本身**（`_ssh` 实例身份，`identical` 比较）。Manager 更换为多个
/// 不同 connection 时，不同实例各自作为新键独立执行一次安装。失败时从 memo 移除，
/// 以便下次请求重试。
library;

import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../command/command_result.dart';
import '../../sftp/sftp_service.dart';
import '../../ssh/ssh_client.dart';
import 'herdr_caret_helper_manifest.dart';
import 'herdr_caret_helper_types.dart';
import 'herdr_caret_shell_args.dart';
import 'herdr_caret_ssh.dart';

/// 负责远端部署 helper 的安装器。
class HerdrCaretInstaller {
  /// 远端部署目录（位于缓存根目录下）。
  static const String remoteInstallDir = 'mux-pod/herdr-caret';

  /// helper 部署后的权限（rwx------）。
  static const String remoteFileMode = '0700';

  final SshClient _ssh;
  final HerdrCaretHelperManifest _manifest;
  final HerdrCaretBinaryLoader _binaryLoader;
  final SftpService _sftpService;
  final HerdrCaretSshRunner _sshRunner;

  /// 按 connection 记录的安装 memo（避免同一连接重复安装）。
  final Map<Object, Future<HerdrCaretInstallation>> _installMemo = {};

  HerdrCaretInstaller({
    required SshClient ssh,
    required HerdrCaretHelperManifest manifest,
    required HerdrCaretSshRunner sshRunner,
    HerdrCaretBinaryLoader? binaryLoader,
    SftpService? sftpService,
  }) : _ssh = ssh,
       _manifest = manifest,
       _sshRunner = sshRunner,
       _binaryLoader = binaryLoader ?? rootBundleLoad,
       _sftpService = sftpService ?? SftpService();

  static Future<Uint8List> rootBundleLoad(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// 部署操作按 connection 做 memoize 加 single-flight 合并。
  ///
  /// 失败时从 memo 移除，保证下次请求可以重试。
  Future<HerdrCaretInstallation> ensureInstalled(Duration timeout) {
    final existing = _installMemo[_ssh];
    if (existing != null) return existing;
    final future = _install(timeout);
    _installMemo[_ssh] = future;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_installMemo[_ssh], future)) {
          _installMemo.remove(_ssh);
        }
      },
    );
    return future;
  }

  Future<HerdrCaretInstallation> _install(Duration timeout) async {
    // 1. 通过 uname 判断远端平台
    final osResult = await _sshRunner.exec('uname -s', timeout: timeout);
    _requireExitCodeZero(
      osResult,
      'uname -s',
      HerdrCaretHelperFailure.connectFailed,
    );
    final os = osResult.stdout.trim();
    final archResult = await _sshRunner.exec('uname -m', timeout: timeout);
    _requireExitCodeZero(
      archResult,
      'uname -m',
      HerdrCaretHelperFailure.connectFailed,
    );
    final arch = archResult.stdout.trim();
    if (os.isEmpty || arch.isEmpty) {
      _fail(
        HerdrCaretHelperFailure.connectFailed,
        'Unable to determine remote platform',
      );
    }

    // 2. 从 manifest 中选择对应平台条目
    final platform = _manifest.selectFor(os, arch);
    if (platform == null) {
      _fail(
        HerdrCaretHelperFailure.unsupported,
        'Platform is not supported: '
        '${HerdrCaretHelperManifest.normalizeOs(os)}'
        '/${HerdrCaretHelperManifest.normalizeArch(arch)}',
      );
    }

    // 3. 从打包资源读取二进制并校验 sha256/大小
    final Uint8List bytes;
    try {
      bytes = await _binaryLoader(platform.asset);
    } catch (e) {
      _fail(
        HerdrCaretHelperFailure.uploadFailed,
        'Failed to load helper asset from bundle',
        e,
      );
    }
    if (!platform.matchesBytes(bytes)) {
      _fail(
        HerdrCaretHelperFailure.hashMismatch,
        'Bundled helper does not match manifest',
      );
    }
    final expectedSha = platform.sha256.toLowerCase();

    // 4. 从远端环境变量获取缓存根目录
    final baseResult = await _sshRunner.exec(
      // m1 修正：shell 非引号段中的 `\n` 会被去掉反斜杠变成字母 `n`，
      // 因此把格式化模板放在引号内（已在真实 shell 验证）。
      "printf '%s\\n' \"\${XDG_CACHE_HOME:-\$HOME/.cache}\"",
      timeout: timeout,
    );
    _requireExitCodeZero(
      baseResult,
      'cache base',
      HerdrCaretHelperFailure.connectFailed,
    );
    final base = baseResult.stdout.trim();
    if (base.isEmpty) {
      _fail(
        HerdrCaretHelperFailure.connectFailed,
        'Remote cache base is unavailable',
      );
    }

    final remoteDir = p.posix.join(base, remoteInstallDir, expectedSha);
    final remotePath = p.posix.join(remoteDir, _manifest.helperName);

    // 5. 比对远端已有文件的 sha256sum（一致则跳过上传）
    final sumResult = await _sshRunner.exec(
      'sha256sum ${HerdrCaretShellArgs.shellQuote(remotePath)}',
      timeout: timeout,
    );
    if (sumResult.exitCode == 0) {
      final existingHash = _parseSha256Output(sumResult.stdout);
      if (existingHash == expectedSha) {
        _log('${_manifest.helperName}: ready (cached)');
        return HerdrCaretInstallation(
          remotePath: remotePath,
          sha256: expectedSha,
        );
      }
    }
    _log('${_manifest.helperName}: installing');

    // 6. 通过 SFTP 上传到临时文件名 → 复检 sha256/大小 → rename
    final tempPath = p.posix.join(remoteDir, '.${_manifest.helperName}.tmp');
    await _installRemote(
      sftpBytes: bytes,
      platform: platform,
      cacheBase: base,
      remoteDir: remoteDir,
      tempPath: tempPath,
      remotePath: remotePath,
      timeout: timeout,
    );

    // 7. chmod 0700
    final chmodResult = await _sshRunner.exec(
      'chmod $remoteFileMode ${HerdrCaretShellArgs.shellQuote(remotePath)}',
      timeout: timeout,
    );
    if (chmodResult.exitCode != null && chmodResult.exitCode != 0) {
      _fail(
        HerdrCaretHelperFailure.execFailed,
        'Failed to set helper permissions',
      );
    }

    _log('${_manifest.helperName}: ready (installed)');
    return HerdrCaretInstallation(remotePath: remotePath, sha256: expectedSha);
  }

  Future<void> _installRemote({
    required Uint8List sftpBytes,
    required HerdrCaretHelperPlatform platform,
    required String cacheBase,
    required String remoteDir,
    required String tempPath,
    required String remotePath,
    required Duration timeout,
  }) async {
    final SftpClient sftp;
    try {
      sftp = await _ssh.openSftp();
    } catch (e) {
      _fail(
        HerdrCaretHelperFailure.uploadFailed,
        'Failed to open SFTP session',
        e,
      );
    }

    try {
      // SFTP mkdir is not recursive. Create the cache base and helper install
      // hierarchy in order, including when the cache base itself is absent.
      final cacheRoot = p.posix.normalize(cacheBase);
      final installRoot = p.posix.join(cacheRoot, remoteInstallDir);
      final parentRoot = p.posix.dirname(installRoot);
      await _sftpService.ensureDirectory(sftp, cacheRoot);
      await _sftpService.ensureDirectory(sftp, parentRoot);
      await _sftpService.ensureDirectory(sftp, installRoot);
      await _sftpService.ensureDirectory(sftp, remoteDir);
    } catch (e) {
      _fail(
        HerdrCaretHelperFailure.uploadFailed,
        'Failed to create remote directory',
        e,
      );
    }

    try {
      await _sftpService.uploadStream(
        sftp: sftp,
        remoteDir: remoteDir,
        filename: p.posix.basename(tempPath),
        source: Stream.value(sftpBytes),
        totalBytes: sftpBytes.length,
      );
    } catch (e) {
      _fail(HerdrCaretHelperFailure.uploadFailed, 'Failed to upload helper', e);
    }

    // 上传后再次校验 sha256 与大小（针对临时文件）
    final sumResult = await _sshRunner.exec(
      'sha256sum ${HerdrCaretShellArgs.shellQuote(tempPath)}',
      timeout: timeout,
    );
    final remoteHash = sumResult.exitCode == 0
        ? _parseSha256Output(sumResult.stdout)
        : null;
    int? remoteSize;
    try {
      remoteSize = (await sftp.stat(tempPath)).size;
    } catch (_) {
      remoteSize = null;
    }
    if (remoteHash != platform.sha256.toLowerCase() ||
        remoteSize != platform.size) {
      try {
        await sftp.remove(tempPath);
      } catch (_) {
        // 清理失败忽略即可
      }
      _fail(
        HerdrCaretHelperFailure.hashMismatch,
        'Remote helper hash/size mismatch after upload',
      );
    }

    try {
      await sftp.rename(tempPath, remotePath);
    } catch (e) {
      _fail(
        HerdrCaretHelperFailure.uploadFailed,
        'Failed to move helper into place',
        e,
      );
    }
  }

  /// 从 `sha256sum` 输出中提取首个 token（小写十六进制）。
  ///
  /// 格式不合法时返回 null。
  static String? _parseSha256Output(String output) {
    final token = output.trim().split(RegExp(r'\s+')).firstOrNull;
    if (token == null || token.length != 64) return null;
    for (final unit in token.codeUnits) {
      final isHexDigit =
          (unit >= 0x30 && unit <= 0x39) || (unit >= 0x61 && unit <= 0x66);
      if (!isHexDigit) return null;
    }
    return token;
  }

  void _requireExitCodeZero(
    CommandResult result,
    String what,
    HerdrCaretHelperFailure failure,
  ) {
    if (result.exitCode != null && result.exitCode != 0) {
      _fail(failure, '$what exited with ${result.exitCode}');
    }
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

  void _log(String message) {
    if (kDebugMode) {
      debugPrint('[herdr-caret] $message');
    }
  }
}
