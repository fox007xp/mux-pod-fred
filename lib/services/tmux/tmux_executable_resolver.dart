library;

import 'package:flutter/foundation.dart';

/// 检测 tmux 可执行文件路径所需的最小执行能力。
///
/// 不把 [SshClient] 等 transport 实现直接暴露给 tmux 层，
/// 检测只使用该接口。
abstract interface class TmuxPathDetector {
  bool get isConnected;
  Future<String> exec(String command, {Duration? timeout});
  Future<({String stdout, String stderr, int? exitCode})> execWithExitCode(
    String command, {
    Duration? timeout,
  });
}

/// 检测 tmux 可执行文件路径，并解析命令中的 `tmux`。
class TmuxExecutableResolver {
  String? _tmuxPath;
  String? _customPath;

  /// 已检测到的 tmux 绝对路径（未检测到则为 null）。
  String? get tmuxPath => _tmuxPath;

  /// 用户显式指定的 tmux 路径（未指定则为 null）。
  String? get customPath => _customPath;

  /// 已检测到的 tmux 路径，未检测到时为 `tmux` 命令名。
  ///
  /// 返回值是未加引号的原始命令/路径。拼进 shell 字符串时请
  /// 使用 [shQuote]。
  String get tmuxBin {
    final path = _tmuxPath ?? _customPath;
    if (path != null) return path;
    return 'tmux';
  }

  // inventory: SSH-LIFE-005
  /// 在远端检测 tmux 可执行文件。
  ///
  /// 若指定了 [executablePath]，只检查其是否存在，
  /// 成功则使用它，失败则置为 `null`。
  /// 未指定 [executablePath] 时，依次尝试经登录 shell 的
  /// `command -v tmux` 与已知路径回退。
  ///
  Future<void> detect(
    TmuxPathDetector detector, {
    String? executablePath,
  }) async {
    if (!detector.isConnected) return;

    final path = (executablePath?.isNotEmpty == true) ? executablePath : null;

    if (path != null) {
      _customPath = path;
      final result = await detector.execWithExitCode(
        'test -x ${shQuote(path)}',
      );
      if (result.exitCode == 0) {
        _tmuxPath = path;
        debugPrint(
          'TmuxExecutableResolver: user-specified path verified: $_tmuxPath',
        );
        return;
      }
      debugPrint(
        'TmuxExecutableResolver: user-specified path not found: $path',
      );
      _tmuxPath = null;
      return;
    }

    // Step 1：经登录 shell 检测
    try {
      final output = await detector.exec(r"$SHELL -lc 'command -v tmux'");
      final path = output.trim();
      if (path.isNotEmpty && path.startsWith('/')) {
        _tmuxPath = path;
        debugPrint('TmuxExecutableResolver: found via login shell: $path');
        return;
      }
    } catch (e) {
      debugPrint('TmuxExecutableResolver: login shell detection failed: $e');
    }

    // Step 2：已知路径回退
    const candidates = [
      '/opt/homebrew/bin/tmux',
      '/usr/local/bin/tmux',
      '/usr/bin/tmux',
    ];

    for (final candidate in candidates) {
      try {
        final result = await detector.execWithExitCode('test -x $candidate');
        if (result.exitCode == 0) {
          _tmuxPath = candidate;
          debugPrint('TmuxExecutableResolver: found via fallback: $candidate');
          return;
        }
      } catch (e) {
        debugPrint('TmuxExecutableResolver: error checking $candidate: $e');
      }
    }

    debugPrint('TmuxExecutableResolver: tmux not found');
    _tmuxPath = null;
  }

  // inventory: SSH-LIFE-006
  /// 把 [command] 中的 `tmux` 启动替换为已解析的绝对路径 + `-u`。
  ///
  /// 若用户指定了显式路径则优先使用，检测失败时也
  /// 直接使用该路径，防止擅自回退到 bare `tmux`。
  /// 仅在未指定时才使用 bare `tmux` 或自动检测到的路径。
  /// 插入的路径已做 [shQuote] 处理，因此可防止用户输入导致的
  /// shell 注入。
  ///
  /// `-u` 是必需的。tmux 客户端只有在 `$TMUX` /
  /// `LC_ALL` / `LC_CTYPE` / `LANG` 如此声明时才会进入 UTF-8 模式，而 SSH 的
  /// 命令通道不会传递其中任何一个。对非 UTF-8 的客户端，
  /// tmux 会把 `-F` 与 `display-message` 的输出交给 `utf8_sanitize()`，
  /// 把 `0x20..0x7e` 之外的所有字节替换为 `_`。会话名
  /// `项目名称示例` 会变成 `______` 送达，用该名字 attach 时无法匹配。
  /// 已带 `-u` 的启动不会重复添加。
  String resolve(String command) {
    final bin = tmuxBin;
    final invocation = bin == 'tmux' ? 'tmux' : shQuote(bin);
    return command.replaceAllMapped(
      RegExp(r'(^|;\s*)tmux\b(?!\s+-u\b)'),
      (m) => '${m[1]}$invocation -u',
    );
  }

  // inventory: SSH-LIFE-007
  /// 用单引号安全地包裹 shell 参数。
  static String shQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";
}
