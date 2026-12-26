/// 持有 tmux 版本信息并判断功能支持情况的类
// inventory: TMUX-VER-001
class TmuxVersionInfo {
  final int major;
  final int minor;

  const TmuxVersionInfo(this.major, this.minor);

  /// 解析 "tmux 3.4" 或 "tmux 2.9a" 形式的字符串
  /// 解析失败时返回 null
  // inventory: TMUX-VER-002
  static TmuxVersionInfo? parse(String versionOutput) {
    final match = RegExp(r'tmux\s+(\d+)\.(\d+)').firstMatch(versionOutput);
    if (match == null) return null;
    return TmuxVersionInfo(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
    );
  }

  /// resize-window -x -y 在 tmux 2.9+ 加入
  // inventory: TMUX-VER-003
  bool get supportsResizeWindow => major > 2 || (major == 2 && minor >= 9);

  /// resize-pane -x -y 在 tmux 1.7+ 加入（实际上所有版本都支持）
  // inventory: TMUX-VER-004
  bool get supportsResizePaneToSize => major > 1 || (major == 1 && minor >= 7);

  @override
  String toString() => 'tmux $major.$minor';

  @override
  bool operator ==(Object other) =>
      other is TmuxVersionInfo && major == other.major && minor == other.minor;

  @override
  int get hashCode => Object.hash(major, minor);
}
