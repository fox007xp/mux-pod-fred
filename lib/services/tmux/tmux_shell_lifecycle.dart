library;

import 'commands/lifecycle_commands.dart';
import 'commands/window_commands.dart';
import 'tmux_executable_resolver.dart';

/// 构建 tmux 会话、窗口、窗格生命周期管理所需的命令字符串。
///
/// 实际向远端写入由调用方（[TmuxCommandExecutor] 实现）负责。
class TmuxShellLifecycle {
  TmuxShellLifecycle({required TmuxExecutableResolver resolver})
    : _resolver = resolver;

  final TmuxExecutableResolver _resolver;

  String? _currentRestoreTrapCommand;

  /// 当前生效的 restore trap 命令（未设置时为 null）。
  String? get currentRestoreTrapCommand => _currentRestoreTrapCommand;

  /// 保存 restore trap 命令。`null` 表示「trap 已解除」。
  void setRestoreTrapCommand(String? command) {
    _currentRestoreTrapCommand = command;
  }

  /// 构建在断线时将 AutoResize 缩小的窗口恢复自动尺寸的 trap 命令。
  String buildRestoreTrapCommand(
    List<String> targets, {
    required String tmuxBin,
  }) {
    final raw = TmuxLifecycleCommands.windowRestoreTrap(
      targets,
      tmuxBin: tmuxBin,
    );
    return _resolver.resolve(raw);
  }

  /// 构建解除 [buildRestoreTrapCommand] 所设 trap 的命令。
  String buildClearRestoreTrapCommand() {
    return TmuxLifecycleCommands.clearWindowRestoreTrap();
  }

  /// 构建将窗口恢复为自动尺寸（跟随客户端）的命令。
  String buildResizeAutoCommand(String target, {required String tmuxBin}) {
    final raw = TmuxWindowCommands.resizeAuto(target);
    final quoted = TmuxExecutableResolver.shQuote(tmuxBin);
    final withBin = raw.replaceAllMapped(
      RegExp(r'(^|;\s*)tmux\b'),
      (m) => '${m[1]}$quoted',
    );
    return _resolver.resolve(withBin);
  }
}
