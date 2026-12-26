import '../backend/domain/multiplexer_pane.dart';
import '../backend/domain/multiplexer_session.dart';
import '../backend/domain/multiplexer_window.dart';
import 'tmux_models.dart';

/// 将 [TmuxSession] 转换为通用 domain 的 [MultiplexerSession]。
///
/// 不改动原有 tmux 模型类（类型转换全部在此扩展中完成）。
extension TmuxSessionDomainMapping on TmuxSession {
  MultiplexerSession toDomain() => MultiplexerSession(
    name: name,
    id: id,
    windowCount: windowCount,
    attached: attached,
    windows: windows.map((w) => w.toDomain()).toList(),
  );
}

/// 将 [TmuxWindow] 转换为通用 domain 的 [MultiplexerWindow]。
extension TmuxWindowDomainMapping on TmuxWindow {
  MultiplexerWindow toDomain() => MultiplexerWindow(
    index: index,
    id: id,
    name: name,
    active: active,
    paneCount: paneCount,
    panes: panes.map((p) => p.toDomain()).toList(),
  );
}

/// 将 [TmuxPane] 转换为通用 domain 的 [MultiplexerPane]。
extension TmuxPaneDomainMapping on TmuxPane {
  MultiplexerPane toDomain() => MultiplexerPane(
    index: index,
    id: id,
    active: active,
    currentPath: currentPath,
    left: left,
    top: top,
    width: width,
    height: height,
  );
}
