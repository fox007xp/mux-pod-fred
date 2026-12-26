import 'package:flutter/material.dart';

import '../../theme/design_colors.dart';
import '../../l10n/l10n_ext.dart';
import '../../widgets/multiplexer_tiles.dart';
import 'herdr/herdr_types.dart';
import 'pane_layout_visualizer.dart' show PaneLayoutVisualizer;
import 'selector_launch.dart' show showMultiplexerSheet;
import 'selector_sheet.dart' show SelectorContent;

/// herdr 选择器显示的适配器（ui/root 区域，实现 HerdrSheetHost）。
///
/// herdr 侧（HerdrSelectorPresenter 等）使用 [HerdrSheetContent]（通用磁贴 +
/// 拼装分割预览），由本类提供 ui 层的通用弹窗骨架
/// 转换为通用 [HerdrSheetContent]（`showMultiplexerSheet`）渲染。依赖方向
/// ui → herdr_types（单向依赖，无循环引用）。
class HerdrSheetHostImpl implements HerdrSheetHost {
  HerdrSheetHostImpl(this.contextOf);

  /// 提供打开弹窗所需 BuildContext 的来源（root State）。
  final BuildContext Function() contextOf;

  @override
  Future<void> show({
    required String title,
    required IconData icon,
    bool topExpected = false,
    required ConcurrentSelectorLoader load,
  }) {
    return showMultiplexerSheet(
      context: contextOf(),
      title: title,
      icon: icon,
      topExpected: topExpected,
      asyncContent: () async {
        final content = await load();
        return SelectorContent(
          headerActions: [
            for (final action in content.headerActions)
              IconButton(
                tooltip: action.tooltip,
                icon: Icon(action.icon),
                onPressed: action.onPressed,
              ),
          ],
          top: content.top == null ? null : _buildTop(content.top!),
          children: [for (final tile in content.tiles) _buildTile(tile)],
        );
      },
    );
  }

  Widget _buildTop(HerdrSheetTopData top) {
    return PaneLayoutVisualizer(
      panes: top.window.panes,
      activePaneId: top.activePaneId,
      onPaneSelected: top.onSelectPane,
      onSplitRequested: top.onSplitPane,
    );
  }

  Widget _buildTile(HerdrSheetTile tile) {
    // 兼容 HEAD：workspace / tab / pane 使用专用 tile（测试引用其类型）
    // 来渲染。通用 ListTile 只在未指定类型时使用（实际业务中已不用）。
    if (tile.session != null) {
      return MultiplexerSessionTile(
        key: tile.key,
        session: tile.session!,
        isActive: tile.isActive,
        onTap: tile.onTap,
      );
    }
    if (tile.window != null) {
      return MultiplexerWindowTile(
        key: tile.key,
        window: tile.window!,
        isActive: tile.isActive,
        onTap: tile.onTap,
        onRename: tile.onRename,
        onResize: tile.onResize,
        onClose: tile.onClose,
      );
    }
    if (tile.pane != null) {
      return MultiplexerPaneTile(
        key: tile.key,
        pane: tile.pane!,
        paneTitle: tile.title ?? '',
        subtitle: tile.subtitle,
        isActive: tile.isActive,
        onTap: tile.onTap,
        onLongPress: tile.onLongPress,
        onResize: tile.onResize,
        onClose: tile.onClose,
      );
    }
    final primary = Theme.of(contextOf()).colorScheme.primary;
    final colorScheme = Theme.of(contextOf()).colorScheme;
    final l10n = contextOf().l10n;
    final hasActions =
        tile.onRename != null || tile.onResize != null || tile.onClose != null;
    return ListTile(
      key: tile.key,
      leading: tile.isActive ? Icon(Icons.check, color: primary) : null,
      title: tile.title == null
          ? null
          : Text(
              tile.title!,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: tile.isActive
                    ? primary
                    : colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
      subtitle: tile.subtitle == null ? null : Text(tile.subtitle!),
      trailing: hasActions
          ? PopupMenuButton<String>(
              icon: Icon(
                Icons.more_vert,
                size: 20,
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
              padding: EdgeInsets.zero,
              itemBuilder: (menuContext) => [
                if (tile.onRename != null)
                  PopupMenuItem(
                    value: 'rename',
                    child: Row(
                      children: [
                        Icon(
                          Icons.drive_file_rename_outline,
                          size: 18,
                          color: colorScheme.onSurface,
                        ),
                        const SizedBox(width: 8),
                        Text(l10n.muxRenameWindow),
                      ],
                    ),
                  ),
                if (tile.onResize != null)
                  PopupMenuItem(
                    value: 'resize',
                    child: Row(
                      children: [
                        Icon(
                          Icons.aspect_ratio,
                          size: 18,
                          color: colorScheme.onSurface,
                        ),
                        const SizedBox(width: 8),
                        Text(l10n.muxResizePane),
                      ],
                    ),
                  ),
                if (tile.onClose != null)
                  PopupMenuItem(
                    value: 'close',
                    child: Row(
                      children: [
                        Icon(Icons.close, size: 18, color: DesignColors.error),
                        const SizedBox(width: 8),
                        Text(
                          l10n.muxClosePane,
                          style: TextStyle(color: DesignColors.error),
                        ),
                      ],
                    ),
                  ),
              ],
              onSelected: (value) {
                switch (value) {
                  case 'rename':
                    tile.onRename?.call();
                  case 'resize':
                    tile.onResize?.call();
                  case 'close':
                    tile.onClose?.call();
                }
              },
            )
          : null,
      onTap: tile.onTap,
      onLongPress: tile.onLongPress,
    );
  }
}
