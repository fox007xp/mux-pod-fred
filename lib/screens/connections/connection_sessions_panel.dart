import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/l10n_ext.dart';
import '../../services/backend/domain/multiplexer_backend.dart'
    show MultiplexerBackendKind;
import '../../services/backend/domain/multiplexer_session.dart'
    show MultiplexerSession;
import '../../theme/design_colors.dart';

/// 卡片展开时的会话列表面板。
///
/// 原为 `_ConnectionCardState._buildDomainExpandedContent`（private）。
/// **不 watch provider** 的 StatelessWidget，通过 props 接收已派生的
/// 数据（`liveWindowCounts`）与回调。
class ExpandedSessionsPanel extends StatelessWidget {
  final List<MultiplexerSession> sessions;

  /// 来自活跃会话 provider 的最新窗口数（由调用方 State 派生）。
  final Map<String, int> liveWindowCounts;
  final bool isLoading;
  final String? sessionError;

  /// 仅在主机密钥不一致错误时非空：跳转到设置中的对应项。
  final VoidCallback? onOpenHostKeySettings;
  final MultiplexerBackendKind backendKind;
  final VoidCallback onReload;
  final VoidCallback onNewSession;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// 点击会话行（打开终端），实际路由跳转由调用方执行。
  final void Function(String sessionName, String? sessionId) onSessionTap;

  /// 会话行的结束按钮（tmux: kill / herdr: 关闭 workspace）。
  /// [isLoading] 期间禁用。
  final void Function(MultiplexerSession session) onKill;

  const ExpandedSessionsPanel({
    super.key,
    required this.sessions,
    required this.liveWindowCounts,
    required this.isLoading,
    required this.sessionError,
    this.onOpenHostKeySettings,
    required this.backendKind,
    required this.onReload,
    required this.onNewSession,
    required this.onEdit,
    required this.onDelete,
    required this.onSessionTap,
    required this.onKill,
  });

  bool get _isHerdr => backendKind == MultiplexerBackendKind.herdr;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF15161C) : const Color(0xFFF8F9FA),
        border: Border(
          top: BorderSide(
            color: isDark ? DesignColors.borderDark : DesignColors.borderLight,
          ),
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sessions Section Header with Reload Button
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Text(
                  context.l10n.connActiveSessions,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? DesignColors.textMuted
                        : DesignColors.textMutedLight,
                    letterSpacing: 1.5,
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: 48,
                  height: 48,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    icon: Icon(
                      Icons.refresh,
                      color: isDark
                          ? DesignColors.textMuted
                          : DesignColors.textMutedLight,
                    ),
                    onPressed: isLoading ? null : onReload,
                    tooltip: context.l10n.connReloadSessions,
                  ),
                ),
              ],
            ),
          ),
          // Sessions List
          if (isLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (sessionError != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    sessionError!,
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 12,
                      color: DesignColors.error,
                    ),
                  ),
                  if (onOpenHostKeySettings != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: TextButton.icon(
                        key: const ValueKey('openHostKeySettings'),
                        icon: const Icon(Icons.key_off, size: 16),
                        label: Text(context.l10n.settingsClearHostKeys),
                        onPressed: onOpenHostKeySettings,
                      ),
                    ),
                ],
              ),
            )
          else if (sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                _isHerdr
                    ? context.l10n.connNoWorkspacesFound
                    : context.l10n.connNoSessionsFound,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 12,
                  color: isDark
                      ? DesignColors.textMuted
                      : DesignColors.textMutedLight,
                ),
              ),
            )
          else
            ..._buildSessionRows(context, colorScheme, isDark),
          // 新建会话 / 新建 workspace 按钮（Q-05：herdr 下同样启用）
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: OutlinedButton.icon(
              onPressed: onNewSession,
              icon: const Icon(Icons.add, size: 16),
              label: Text(
                _isHerdr
                    ? context.l10n.connNewWorkspace
                    : context.l10n.connNewSession,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: colorScheme.primary.withValues(alpha: 0.8),
                side: BorderSide(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                  style: BorderStyle.solid,
                ),
                padding: const EdgeInsets.symmetric(vertical: 10),
                minimumSize: const Size(double.infinity, 0),
              ),
            ),
          ),
          Divider(
            color: isDark ? DesignColors.borderDark : DesignColors.borderLight,
            height: 1,
          ),
          // Action Buttons
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit, size: 16),
                    label: Text(context.l10n.connEdit),
                    style: TextButton.styleFrom(
                      foregroundColor: isDark
                          ? DesignColors.textSecondary
                          : DesignColors.textSecondaryLight,
                    ),
                  ),
                ),
                Expanded(
                  child: TextButton.icon(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete, size: 16),
                    label: Text(context.l10n.connDelete),
                    style: TextButton.styleFrom(
                      foregroundColor: DesignColors.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSessionRows(
    BuildContext context,
    ColorScheme colorScheme,
    bool isDark,
  ) {
    return sessions.map((session) {
      final windowCount =
          liveWindowCounts[session.id ?? session.name] ?? session.windowCount;
      return SessionRow(
        session: session,
        windowCount: windowCount,
        onTap: () => onSessionTap(session.name, session.id),
        onKill: isLoading ? null : () => onKill(session),
        isHerdr: _isHerdr,
        colorScheme: colorScheme,
        isDark: isDark,
      );
    }).toList();
  }
}

/// 通用 domain 会话行（终端图标、名称、窗口数、状态、结束按钮）。
///
/// 原为 `_ConnectionCardState._buildDomainSessionItems`（private）。通过 props 接收
/// 已派生的 [windowCount] 与回调。
class SessionRow extends StatelessWidget {
  final MultiplexerSession session;
  final int windowCount;
  final VoidCallback onTap;
  final VoidCallback? onKill;
  final bool isHerdr;
  final ColorScheme colorScheme;
  final bool isDark;

  const SessionRow({
    super.key,
    required this.session,
    required this.windowCount,
    required this.onTap,
    required this.onKill,
    required this.isHerdr,
    required this.colorScheme,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final isAttached = session.attached;
    return InkWell(
      // 点击打开可执行变更操作的终端页
      // TerminalScreen（tmux / herdr 均支持变更，Q-05）
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.terminal,
              size: 16,
              color: isAttached
                  ? colorScheme.primary
                  : (isDark
                        ? DesignColors.textMuted
                        : DesignColors.textMutedLight),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    session.name,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    context.l10n.connWindowsCount(windowCount),
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 11,
                      color: isDark
                          ? DesignColors.textMuted
                          : DesignColors.textMutedLight,
                    ),
                  ),
                ],
              ),
            ),
            // Status Badge（Attached / Detached）
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: isAttached
                    ? (isDark
                          ? DesignColors.connectedCardDark.withValues(
                              alpha: 0.5,
                            )
                          : DesignColors.connectedCardLight)
                    : (isDark
                          ? DesignColors.borderDark
                          : DesignColors.borderLight),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: isAttached
                      ? (isDark
                            ? DesignColors.connectedCardBorderDark.withValues(
                                alpha: 0.7,
                              )
                            : DesignColors.connectedCardBorderLight)
                      : (isDark
                            ? DesignColors.borderDark
                            : DesignColors.borderLight),
                ),
              ),
              child: Text(
                isAttached
                    ? context.l10n.connAttached
                    : context.l10n.connDetached,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: isAttached
                      ? (isDark
                            ? DesignColors.connectedCardTextDark
                            : DesignColors.connectedCardTextLight)
                      : (isDark
                            ? DesignColors.textMuted
                            : DesignColors.textMutedLight),
                ),
              ),
            ),
            // 结束按钮（tmux: 结束会话 / herdr: 关闭 workspace，Q-05）
            const SizedBox(width: 4),
            SizedBox(
              width: 48,
              height: 48,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 16,
                icon: const Icon(Icons.delete, color: DesignColors.error),
                onPressed: onKill,
                tooltip: isHerdr
                    ? context.l10n.connKillWorkspaceTooltip
                    : context.l10n.connKillSessionTooltip,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
