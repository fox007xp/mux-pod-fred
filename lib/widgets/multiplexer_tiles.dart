import 'package:flutter/material.dart';

import 'package:flutter_muxpod/l10n/l10n_ext.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_pane.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_session.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_window.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';
import 'package:flutter_muxpod/widgets/active_list_tile.dart';

/// 通用领域会话模型使用的 ListTile
///
/// TmuxSessionTile 的通用领域版本，将 tmux session 或 herdr workspace 统一按
/// [MultiplexerSession] 展示。
class MultiplexerSessionTile extends StatelessWidget {
  final MultiplexerSession session;
  final bool isActive;
  final VoidCallback? onTap;
  final Widget? trailing;

  const MultiplexerSessionTile({
    super.key,
    required this.session,
    required this.isActive,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return ActiveListTile(
      isActive: isActive,
      leading: Icon(
        Icons.folder,
        color: ActiveListTile.iconColor(context, isActive: isActive),
      ),
      title: session.name,
      subtitle: context.l10n.muxWindowCount(session.windowCount),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

/// 通用领域窗口模型使用的 ListTile
///
/// TmuxWindowTile 的通用领域版本，将 tmux window 或 herdr tab 统一按
/// [MultiplexerWindow] 展示。
class MultiplexerWindowTile extends StatelessWidget {
  final MultiplexerWindow window;
  final bool isActive;
  final VoidCallback? onTap;
  final VoidCallback? onRename;
  final VoidCallback? onResize;
  final String? resizeLabel;
  final VoidCallback? onClose;

  const MultiplexerWindowTile({
    super.key,
    required this.window,
    required this.isActive,
    this.onTap,
    this.onRename,
    this.onResize,
    this.resizeLabel,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return ActiveListTile(
      isActive: isActive,
      leading: Icon(
        Icons.tab,
        color: ActiveListTile.iconColor(context, isActive: isActive),
      ),
      title: '${window.index}: ${window.name}',
      subtitle: context.l10n.muxPaneCount(window.paneCount),
      trailing: onRename != null || onResize != null || onClose != null
          ? PopupMenuButton<String>(
              icon: Icon(
                Icons.more_vert,
                size: 20,
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
              padding: EdgeInsets.zero,
              itemBuilder: (menuContext) => [
                if (onRename != null)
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
                        Text(context.l10n.muxRenameWindow),
                      ],
                    ),
                  ),
                if (onResize != null)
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
                        Text(resizeLabel ?? context.l10n.muxResizeWindow),
                      ],
                    ),
                  ),
                if (onClose != null)
                  PopupMenuItem(
                    value: 'close',
                    child: Row(
                      children: [
                        Icon(Icons.close, size: 18, color: DesignColors.error),
                        const SizedBox(width: 8),
                        Text(
                          context.l10n.muxCloseWindow,
                          style: TextStyle(color: DesignColors.error),
                        ),
                      ],
                    ),
                  ),
              ],
              onSelected: (value) {
                if (value == 'rename') {
                  onRename?.call();
                } else if (value == 'resize') {
                  onResize?.call();
                } else if (value == 'close') {
                  onClose?.call();
                }
              },
            )
          : null,
      onTap: onTap,
    );
  }
}

/// 通用领域窗格模型使用的 ListTile
///
/// TmuxPaneTile 的通用领域版本，将 tmux pane 或 herdr pane 统一按
/// [MultiplexerPane] 展示。
///
/// 副标题由调用方传入（tmux 传 'WxH'，herdr 传 null 或 pane.id）。
class MultiplexerPaneTile extends StatelessWidget {
  final MultiplexerPane pane;
  final String paneTitle;
  final String? subtitle;
  final bool isActive;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onResize;
  final VoidCallback? onClose;

  const MultiplexerPaneTile({
    super.key,
    required this.pane,
    required this.paneTitle,
    this.subtitle,
    required this.isActive,
    this.onTap,
    this.onLongPress,
    this.onResize,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return ActiveListTile(
      isActive: isActive,
      leading: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: isActive
              ? colorScheme.primary.withValues(alpha: 0.2)
              : colorScheme.onSurface.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive
                ? colorScheme.primary.withValues(alpha: 0.5)
                : colorScheme.onSurface.withValues(alpha: 0.1),
          ),
        ),
        child: Center(
          child: Text(
            '${pane.index}',
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isActive
                  ? colorScheme.primary
                  : colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ),
      ),
      title: paneTitle,
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onResize != null || onClose != null)
            PopupMenuButton<String>(
              icon: Icon(
                Icons.more_vert,
                size: 20,
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
              padding: EdgeInsets.zero,
              itemBuilder: (menuContext) => [
                if (onResize != null)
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
                        Text(context.l10n.muxResizePane),
                      ],
                    ),
                  ),
                if (onClose != null)
                  PopupMenuItem(
                    value: 'close',
                    child: Row(
                      children: [
                        Icon(Icons.close, size: 18, color: DesignColors.error),
                        const SizedBox(width: 8),
                        Text(
                          context.l10n.muxClosePane,
                          style: TextStyle(color: DesignColors.error),
                        ),
                      ],
                    ),
                  ),
              ],
              onSelected: (value) {
                if (value == 'resize') {
                  onResize?.call();
                } else if (value == 'close') {
                  onClose?.call();
                }
              },
            ),
        ],
      ),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}
