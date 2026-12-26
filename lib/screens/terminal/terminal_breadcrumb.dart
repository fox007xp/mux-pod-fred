import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'widgets/reconnect_indicators.dart'
    show DisconnectedIndicator, ReconnectingIndicator;
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_ext.dart';
import '../../providers/ssh_provider.dart';
import '../../providers/tmux_provider.dart';
// inventory: TERM-BREAD-000
import '../../theme/design_colors.dart';
import 'terminal_overlays.dart';
import 'widgets/ansi_terminal_model.dart';

/// 从 pane ID（"w1:p1" / "w1:t1:p1"）尽力推导所属的 tab ID。
///
/// 三段式返回 "w1:t1"，两段式返回 null（未知）。用于不带快照
/// 解析（HerdrPane.tabId）的路径（直接指定、选择器）
/// 的回退（L-1）。已有解析出的实际值时优先用实际值。
String? herdrTabIdFromPaneId(String paneId) {
  final segments = paneId.split(':');
  if (segments.length >= 3) return segments.take(2).join(':');
  return null;
}

/// 返回 pane ID（例如 "w1:p1"）的面包屑显示名（'Pane N'）。
///
/// 从最后一段提取编号（"w1:p1" → "Pane 1"）。提取不到时
/// 返回 "Pane 0"。A10 的 currentPath 优先规则在选择器侧应用，
/// 面包屑统一按编号生成。
String herdrPaneSegmentLabel(String paneId, AppLocalizations l10n) {
  final last = paneId.split(':').last;
  final digits = last.replaceAll(RegExp(r'\D'), '');
  final index = int.tryParse(digits) ?? 0;
  return l10n.termPaneLabel(index);
}

/// 面包屑渲染用的公共数据（A9）。
///
/// tmux 路径（[buildTmuxBreadcrumb]）和 herdr 路径（[buildHerdrBreadcrumb]）
/// 都转换成这份数据，[TerminalBreadcrumbHeader] 只接收这份数据
/// 来渲染（backend 分支只留在数据生成侧）。
class BreadcrumbData {
  /// 会话名（tmux）或 workspace 标签（herdr）。
  final String session;

  /// 窗口名。null 时不显示（未连接等）。
  final String? window;

  /// pane 显示字符串（例如 "Pane 0"）。null 时不显示。
  final String? pane;

  /// 点击会话/workspace 段（显示选择器）。
  final VoidCallback? onSessionTap;

  /// 点击窗口段（显示选择器）。
  final VoidCallback? onWindowTap;

  /// 点击 pane 段（显示选择器）。
  final VoidCallback? onPaneTap;

  const BreadcrumbData({
    required this.session,
    this.window,
    this.pane,
    this.onSessionTap,
    this.onWindowTap,
    this.onPaneTap,
  });
}

/// tmux 路径：把 [TmuxState] 转换成面包屑渲染用数据（A9）。
///
/// [isDisconnected]（不能发送特殊键、未连接）时切换为简易显示（只显示 session）
/// ，并禁用选择器点击。
BreadcrumbData buildTmuxBreadcrumb({
  required TmuxState tmuxState,
  required bool isDisconnected,
  required String fallbackSessionName,
  required AppLocalizations l10n,
  required VoidCallback? onSessionTap,
  required VoidCallback? onWindowTap,
  required VoidCallback? onPaneTap,
}) {
  final activePane = tmuxState.activePane;
  return BreadcrumbData(
    session: isDisconnected
        ? (fallbackSessionName.isNotEmpty
              ? fallbackSessionName
              : (tmuxState.activeSessionName ?? ''))
        : (tmuxState.activeSessionName ?? ''),
    window: isDisconnected ? null : (tmuxState.activeWindow?.name ?? ''),
    pane: isDisconnected || activePane == null
        ? null
        : l10n.termPaneLabel(activePane.index),
    onSessionTap: isDisconnected ? null : onSessionTap,
    onWindowTap: isDisconnected ? null : onWindowTap,
    onPaneTap: isDisconnected ? null : onPaneTap,
  );
}

/// 把 herdr 的 pane / tab 显示状态转换成面包屑渲染用数据（A9）。
///
/// - session/workspace 段 → workspace 选择器
/// - window/tab 段 → tab 选择器
/// - pane 段 → pane 选择器
BreadcrumbData buildHerdrBreadcrumb({
  required String? workspaceLabel,
  required String? tabId,
  required String? tabLabel,
  required String? paneId,
  required String fallbackSessionName,
  required AppLocalizations l10n,
  required VoidCallback onSessionTap,
  required VoidCallback onWindowTap,
  required VoidCallback onPaneTap,
}) {
  return BreadcrumbData(
    session: workspaceLabel ?? fallbackSessionName,
    // M-4：tab 段不提取数字，而是显示快照解析出的实际标签。
    window: tabId != null ? (tabLabel ?? tabId) : null,
    pane: paneId != null ? herdrPaneSegmentLabel(paneId, l10n) : null,
    onSessionTap: onSessionTap,
    onWindowTap: onWindowTap,
    onPaneTap: onPaneTap,
  );
}

/// 面包屑的一个段（图标 + 标签 + 下拉箭头）。
class BreadcrumbItem extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool isActive;
  final bool isSelected;
  final VoidCallback? onTap;

  const BreadcrumbItem({
    super.key,
    required this.label,
    this.icon,
    this.isActive = false,
    this.isSelected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: isSelected
            ? BoxDecoration(
                color: colorScheme.onSurface.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: colorScheme.onSurface.withValues(alpha: 0.05),
                ),
              )
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 12,
                color: isActive
                    ? colorScheme.primary
                    : (isSelected
                          ? colorScheme.onSurface
                          : colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label.isEmpty ? '...' : label,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 11,
                fontWeight: isActive || isSelected
                    ? FontWeight.w700
                    : FontWeight.w400,
                color: isActive
                    ? colorScheme.primary
                    : (isSelected
                          ? colorScheme.onSurface
                          : colorScheme.onSurface.withValues(alpha: 0.5)),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 2),
              Icon(
                Icons.arrow_drop_down,
                size: 14,
                color: isActive
                    ? colorScheme.primary.withValues(alpha: 0.7)
                    : colorScheme.onSurface.withValues(alpha: 0.38),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 面包屑的分隔符（'/'）。
class BreadcrumbSeparator extends StatelessWidget {
  const BreadcrumbSeparator({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        '/',
        style: GoogleFonts.jetBrainsMono(
          fontSize: 10,
          fontWeight: FontWeight.w300,
          color: colorScheme.onSurface.withValues(alpha: 0.2),
        ),
      ),
    );
  }
}

/// 顶部的面包屑导航头（A9）。
///
/// [data] 是按 backend 路径生成好的公共数据（[buildTmuxBreadcrumb] /
/// [buildHerdrBreadcrumb]）。渲染逻辑集中在这个 widget 里。
/// 还包含模式显示、缩放倍率、持续显示（latency / reconnect）、文件浏览器
/// 按钮和设置按钮。
class TerminalBreadcrumbHeader extends StatelessWidget {
  final BreadcrumbData data;

  /// 当前终端模式（非 normal 时显示模式指示器）。
  final TerminalMode mode;

  /// 点击模式指示器（回到 normal）。
  final VoidCallback onExitToNormalMode;

  /// 是否处于缩放中（决定是否显示缩放倍率）。
  final bool isZoomed;

  /// 当前缩放倍率（百分比显示的来源）。
  final double effectiveZoom;

  /// 延迟显示（随轮询更新变化）。
  final ValueListenable<int> latencyNotifier;

  /// 连接状态（用于渲染重连指示器）。
  final SshState sshState;

  /// 排队的字符数（显示在重连指示器内）。
  final int queuedCount;

  /// 立即重连（错误/重连指示器）。
  final VoidCallback onRetryNow;

  /// #125：重连指示器用（倒计时、key、点击开关）。
  final ValueListenable<int?> reconnectCountdown;
  final GlobalKey reconnectIndicatorKey;
  final VoidCallback onToggleReconnectPanel;

  /// 能否发送特殊键（未连接时隐藏文件浏览器按钮）。
  final bool canSendSpecialKey;

  /// 点击文件浏览器按钮。
  final VoidCallback? onFileBrowser;

  /// 点击设置（终端菜单）按钮。
  final VoidCallback onMenuOpen;

  const TerminalBreadcrumbHeader({
    super.key,
    required this.data,
    required this.mode,
    required this.onExitToNormalMode,
    required this.isZoomed,
    required this.effectiveZoom,
    required this.latencyNotifier,
    required this.sshState,
    required this.queuedCount,
    required this.onRetryNow,
    required this.reconnectCountdown,
    required this.reconnectIndicatorKey,
    required this.onToggleReconnectPanel,
    required this.canSendSpecialKey,
    this.onFileBrowser,
    required this.onMenuOpen,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 把 SafeArea 放在外层，留出状态栏的空间
    return SafeArea(
      bottom: false,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: colorScheme.surface.withValues(alpha: 0.9),
          border: Border(
            bottom: BorderSide(color: colorScheme.outline, width: 1),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(width: 8),
            // Breadcrumb navigation
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // 会话名（未连接时不可点击）
                    // inventory: TERM-DIALOG-004
                    BreadcrumbItem(
                      label: data.session,
                      icon: Icons.folder,
                      isActive: true,
                      onTap: data.onSessionTap,
                    ),
                    // 窗口（tab）段。herdr（T11）下显示当前
                    // 目标（workspace/tab/pane）。
                    if (data.window != null) ...[
                      // inventory: TERM-DIALOG-005
                      const BreadcrumbSeparator(),
                      BreadcrumbItem(
                        label: data.window!,
                        icon: Icons.tab,
                        isSelected: true,
                        onTap: data.onWindowTap,
                      ),
                    ],
                    // pane 段（与 window 独立。herdr 下即使 pane ID 是
                    // 两段式也显示）
                    if (data.pane != null) ...[
                      const BreadcrumbSeparator(),
                      BreadcrumbItem(
                        label: data.pane!,
                        icon: Icons.terminal,
                        isActive: false,
                        onTap: data.onPaneTap,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // 在面包屑和右侧指示器组之间必定留出间距。
            // 没有它的话滚动提示等会紧贴面包屑，看起来重叠。
            const SizedBox(width: 8),
            // 模式 indicator（H2）：scrollSend 期间也显示，用图标区分模式。
            if (mode != TerminalMode.normal)
              GestureDetector(
                onTap: onExitToNormalMode,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: DesignColors.warning.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: DesignColors.warning.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        mode == TerminalMode.scrollSend
                            ? Icons.swipe_up
                            : Icons.unfold_more,
                        size: 12,
                        color: DesignColors.warning,
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.close, size: 12, color: DesignColors.warning),
                    ],
                  ),
                ),
              ),
            // Zoom indicator
            if (isZoomed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: DesignColors.warning.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '${(effectiveZoom * 100).round()}%',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: DesignColors.warning,
                  ),
                ),
              ),
            // Latency / Reconnect indicator（用 ValueListenableBuilder 把轮询更新限定在局部）
            ValueListenableBuilder<int>(
              valueListenable: latencyNotifier,
              builder: (context, latency, _) => sshState.isReconnecting
                  ? ReconnectingIndicator(
                      key: reconnectIndicatorKey,
                      countdown: reconnectCountdown,
                      isWaitingForNetwork: sshState.isWaitingForNetwork,
                      attempt: sshState.reconnectAttempt,
                      onTap: onToggleReconnectPanel,
                    )
                  : sshState.isConnected
                  ? LatencyIndicator(latency: latency)
                  : DisconnectedIndicator(
                      queuedCount: queuedCount,
                      onReconnectNow: onRetryNow,
                    ),
            ),
            // File browser button（非 normal、未连接（不能发送特殊键）时
            // 隐藏以腾出位置。H2：scrollSend 期间也隐藏 = 只在 `== normal` 时显示）
            if (mode == TerminalMode.normal && canSendSpecialKey)
              IconButton(
                // inventory: TERM-FILE-001
                onPressed: onFileBrowser,
                icon: Icon(
                  Icons.folder_outlined,
                  size: 16,
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
                padding: const EdgeInsets.all(8),
                constraints: const BoxConstraints(),
                tooltip: context.l10n.termFileBrowser,
              ),
            // Menu button（终端菜单；提供 tooltip 作为 TalkBack 语义标签）
            IconButton(
              // inventory: TERM-DIALOG-002
              onPressed: onMenuOpen,
              icon: Icon(
                Icons.settings,
                size: 16,
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(),
              tooltip: context.l10n.termTerminalOptions,
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
