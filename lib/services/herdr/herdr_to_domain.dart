import '../backend/domain/multiplexer_pane.dart';
import '../backend/domain/multiplexer_session.dart';
import '../backend/domain/multiplexer_window.dart';
import 'herdr_models.dart';

/// 把 [HerdrSnapshot] 转换为通用 domain 的 [MultiplexerSession] 列表。
///
/// 兼容映射：
/// - workspace → session（name=label（为空则取 id）、id=workspace_id、
///   windowCount=tab_count, attached=focused, windows=tabs）
/// - tab → window（index=number、id=tab_id、name=label（为 null 则取 id）、
///   active=focused, paneCount=pane_count, panes）
/// - pane → pane（index=从 pane_id 提取数字（无法提取则按列表顺序）、
///   id=pane_id, active=focused, currentPath=cwd ?? foreground_cwd,
///   left/top/width/height=layout 的 rect（没有则为 0））
///
/// 不修改既有 herdr 模型（转换差异由本扩展侧吸收）。
extension HerdrSnapshotDomainMapping on HerdrSnapshot {
  List<MultiplexerSession> toDomainSessions() {
    final rects = _paneRectsByPaneId();
    return workspaces.map((workspace) {
      final tabs = tabsFor(workspace);
      return MultiplexerSession(
        name: workspace.label.isEmpty ? workspace.id : workspace.label,
        id: workspace.id,
        windowCount: workspace.tabCount,
        attached: workspace.focused,
        windows: tabs.map((tab) {
          final panes = panesFor(tab);
          return MultiplexerWindow(
            index: tab.number,
            id: tab.id,
            name: tab.label ?? tab.id,
            active: tab.focused,
            paneCount: tab.paneCount,
            panes: panes
                .map(
                  (pane) => MultiplexerPane(
                    index: _paneIndexFromId(pane.id, panes.indexOf(pane)),
                    id: pane.id,
                    active: pane.focused,
                    currentPath: pane.cwd ?? pane.foregroundCwd,
                    left: rects[pane.id]?.x ?? 0,
                    top: rects[pane.id]?.y ?? 0,
                    width: rects[pane.id]?.width ?? 0,
                    height: rects[pane.id]?.height ?? 0,
                  ),
                )
                .toList(),
          );
        }).toList(),
      );
    }).toList();
  }

  /// 把 layout 的 pane rect 汇总成以 pane ID 为键的 lookup。
  ///
  /// 多个 layout 中出现同一 pane ID 时，以最后一个 layout 为准（通常
  /// pane ID 在各 layout 间唯一）。没有对应 rect 的 pane 保持 0。
  Map<String, HerdrRect> _paneRectsByPaneId() {
    final map = <String, HerdrRect>{};
    for (final layout in layouts) {
      for (final pane in layout.panes) {
        map[pane.paneId] = pane.rect;
      }
    }
    return map;
  }
}

/// 从 pane ID（例："w1:p1" / "w1:t1:p2"）的末尾段提取数字。
///
/// 无法提取数字时返回 [fallback]（列表顺序）。
int _paneIndexFromId(String paneId, int fallback) {
  final last = paneId.split(':').last;
  final digits = last.replaceAll(RegExp(r'\D'), '');
  return digits.isEmpty ? fallback : (int.tryParse(digits) ?? fallback);
}
