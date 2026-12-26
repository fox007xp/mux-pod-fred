import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/multiplexer_pane.dart';
import '../../services/backend/domain/multiplexer_window.dart';
import '../../services/tmux/tmux_models.dart';
import '../../l10n/app_localizations.dart';

/// 从 [TmuxState] 的树中定位与 pane ID 匹配的 [TmuxPane]（T2）。
TmuxPane? findTmuxPaneIn(TmuxState tmuxState, String paneId) {
  for (final session in tmuxState.sessions) {
    for (final window in session.windows) {
      for (final pane in window.panes) {
        if (pane.id == paneId) return pane;
      }
    }
  }
  return null;
}

/// tmux 的 pane 显示名（沿用 title → currentCommand → 'Pane N' 的既有规则，Q1）。
///
/// 无法从树中定位的 pane ID 返回 'Pane 0'
/// （防御性兜底。实际上面板里的 pane 都来自同一棵树，不会触发）。
String tmuxPaneLabelFor(
  TmuxState tmuxState,
  String paneId,
  AppLocalizations l10n,
) {
  final pane = findTmuxPaneIn(tmuxState, paneId);
  if (pane == null) return l10n.termPaneLabel(0);
  final title = pane.title;
  if (title != null && title.isNotEmpty) return title;
  final command = pane.currentCommand;
  if (command != null && command.isNotEmpty) return command;
  return l10n.termPaneLabel(pane.index);
}

/// tmux 的 pane 副标题（'WxH'，M-2）。无法定位时返回 null。
String? tmuxPaneSubtitleFor(TmuxState tmuxState, MultiplexerPane pane) {
  return findTmuxPaneIn(tmuxState, pane.id)?.sizeString;
}

/// 在 [session] 内定位与 [window] 匹配的 [TmuxWindow]。
TmuxWindow? tmuxWindowOf(TmuxSession session, MultiplexerWindow window) {
  for (final tmuxWindow in session.windows) {
    if (window.id != null && tmuxWindow.id == window.id) return tmuxWindow;
    if (tmuxWindow.index == window.index) return tmuxWindow;
  }
  return null;
}
