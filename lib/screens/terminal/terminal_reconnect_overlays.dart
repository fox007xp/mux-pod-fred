// P4/#125：断连 UX 的浮层组件。
//
// 将通信错误面板（屏幕底部）与重连详情面板（标题栏正下方）
// 从 shell（terminal_view_shell.dart）拆分出的职责独立 widget。
// 状态由 root State 持有（经 TerminalReconnectPanelController 管理），
// 本组件只通过构造参数接收 props。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'widgets/comm_error_panel.dart';
import 'widgets/reconnect_detail_panel.dart';

/// 通信错误面板（从底部滑入并渐显）。
///
/// 在断线或初次连接报错时显示，直到点击 × 或恢复连接才关闭
/// 持续保持显示。
class TerminalCommErrorOverlay extends StatelessWidget {
  final String? title;
  final String? body;
  final String? detail;
  final bool expanded;
  final VoidCallback onToggleExpanded;
  final VoidCallback onRetry;
  final VoidCallback onClose;

  /// "编辑服务器"动作（仅认证失败时非 null）。
  final VoidCallback? onEditServer;

  const TerminalCommErrorOverlay({
    super.key,
    required this.title,
    required this.body,
    required this.detail,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onRetry,
    required this.onClose,
    this.onEditServer,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 12,
      right: 12,
      bottom: 64,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.35,
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.3),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: body != null
              ? CommErrorPanel(
                  title: title ?? '',
                  body: body ?? '',
                  detail: detail ?? '',
                  expanded: expanded,
                  onToggleExpanded: onToggleExpanded,
                  onRetry: onRetry,
                  onEditServer: onEditServer,
                  onClose: onClose,
                )
              : const SizedBox(width: double.infinity),
        ),
      ),
    );
  }
}

/// 重连详情面板（点击标题栏的重连状态指示器展开/收起）。
///
/// 通过 [headerLink] 跟随标题栏下边缘定位。
class TerminalReconnectDetailOverlay extends StatelessWidget {
  final LayerLink headerLink;
  final bool visible;
  final bool isReconnecting;
  final ValueListenable<int?> countdown;
  final int attempt;
  final double arrowRight;

  /// 详情面板"立即重连"的点击处理（root 的 onRetryNow）。
  final VoidCallback onRetryNow;

  const TerminalReconnectDetailOverlay({
    super.key,
    required this.headerLink,
    required this.visible,
    required this.isReconnecting,
    required this.countdown,
    required this.attempt,
    required this.arrowRight,
    required this.onRetryNow,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      right: 0,
      child: CompositedTransformFollower(
        link: headerLink,
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.topRight,
        offset: const Offset(-16, 2),
        child: IgnorePointer(
          ignoring: !visible || !isReconnecting,
          child: AnimatedSwitcher(
            key: const ValueKey('reconnect_tooltip_transition'),
            duration: const Duration(milliseconds: 250),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.topRight,
              children: [...previousChildren, ?currentChild],
            ),
            child: visible && isReconnecting
                ? ReconnectDetailPanel(
                    key: const ValueKey('reconnect_details'),
                    countdown: countdown,
                    attempt: attempt,
                    visible: true,
                    arrowRight: arrowRight,
                    onRetryNow: onRetryNow,
                    width: (MediaQuery.sizeOf(context).width - 32)
                        .clamp(0, 264)
                        .toDouble(),
                  )
                : const SizedBox.shrink(
                    key: ValueKey('reconnect_details_hidden'),
                  ),
          ),
        ),
      ),
    );
  }
}
