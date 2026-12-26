import '../../../services/backend/domain/pane_frame_reader.dart'
    show PaneCaret, PaneHyperlinks;

// inventory: TERM-ENUM-001
/// 滚动模式的来源
enum ScrollModeSource {
  /// 普通模式（不是滚动模式）
  none,

  /// 用户从 UI 手动开启
  manual,

  /// 自动检测到 tmux copy-mode
  tmux,
}

/// 选择模式期间缓冲的更新（C7）。
///
/// 与 [content] 同帧合成的 [caret]、[hyperlinks]（herdr OSC 8
/// 超链接实验功能）、显示目标同一性 [targetIdentity]（`Object?`
/// 不透明令牌，只有 herdr 的显示目标判定知道其内容）成套保存，
/// 应用时由 [TerminalTargetIdentityValidator] 校验，不一致则
/// 丢弃。
class TerminalBufferedUpdate {
  const TerminalBufferedUpdate({
    required this.content,
    this.caret,
    this.hyperlinks,
    this.targetIdentity,
  });

  /// 缓冲的 pane 内容。
  final String content;

  /// 同帧合成的 caret（用于反映到显示）。
  final PaneCaret? caret;

  /// 同帧合成的超链接（用于反映到显示）。
  final PaneHyperlinks? hyperlinks;

  /// 缓冲时刻的显示目标同一性（用于应用时的丢弃判定）。
  final Object? targetIdentity;
}
