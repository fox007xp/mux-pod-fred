import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';

/// 断开状态指示条（初次连接失败等场景显示）。
///
/// 错误文案已移至通信错误面板，这里只简洁展示队列条数
/// 与强制重连入口。
class DisconnectedIndicator extends StatelessWidget {
  /// 待发送队列中的消息条数。
  final int queuedCount;

  /// 「重试」按钮点击处理（触发 reconnectNow）。
  final VoidCallback onReconnectNow;

  const DisconnectedIndicator({
    super.key,
    required this.queuedCount,
    required this.onReconnectNow,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 断线图标
        Icon(
          Icons.link_off,
          size: 12,
          color: DesignColors.error.withValues(alpha: 0.8),
        ),
        const SizedBox(width: 6),

        // 状态文本
        Text(
          context.l10n.termDisconnected,
          style: GoogleFonts.jetBrainsMono(
            fontSize: 10,
            color: DesignColors.error.withValues(alpha: 0.8),
          ),
        ),

        // 队列积压状态
        if (queuedCount > 0) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: DesignColors.primary.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              context.l10n.termChars(queuedCount),
              style: GoogleFonts.jetBrainsMono(
                fontSize: 9,
                color: DesignColors.primary,
              ),
            ),
          ),
        ],

        // 立即重连按钮
        const SizedBox(width: 8),
        GestureDetector(
          onTap: onReconnectNow,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              border: Border.all(
                color: DesignColors.error.withValues(alpha: 0.5),
              ),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              context.l10n.termRetry,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 9,
                color: DesignColors.error,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 重连中指示组件。
///
/// 为免挤压顶栏空间保持紧凑显示：
/// - 正在连接：`${加载圈} Reconnecting (N)`（N 为尝试次数，第 2 次起显示）
/// - 自动重连等待中：`${加载圈} Ns (C)`（N 为剩余秒数倒计时，
///   C 为尝试次数，每秒更新通过 [countdown] 传入）
/// - 断网：`${无信号图标} Offline`
/// 点击展开/收起详细重连面板（倒计时 + 尝试次数）。
/// 「Reconnecting」字样只在正在建立连接时出现，等待退避时只显示倒计时。
class ReconnectingIndicator extends StatelessWidget {
  /// 自动重连等待中的剩余秒数（null 表示不显示）。
  final ValueListenable<int?> countdown;

  /// 是否处于断网状态（显示 Offline）。
  final bool isWaitingForNetwork;

  /// 重连尝试次数。
  final int attempt;

  /// 点击处理（展开/收起详细重连面板）。
  final VoidCallback onTap;

  const ReconnectingIndicator({
    super.key,
    required this.countdown,
    required this.isWaitingForNetwork,
    required this.attempt,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: countdown,
      builder: (context, remainingSeconds, _) {
        final isWaitingForRetry =
            remainingSeconds != null && !isWaitingForNetwork;

        // 状态文本（仅正在连接时显示 Reconnecting）
        final String statusText;
        if (isWaitingForNetwork) {
          statusText = context.l10n.termOffline;
        } else if (isWaitingForRetry) {
          statusText = '${remainingSeconds}s ($attempt)';
        } else {
          statusText =
              context.l10n.termReconnecting +
              (attempt > 1 ? ' ($attempt)' : '');
        }

        final Widget content = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 加载圈或无信号图标
            if (isWaitingForNetwork)
              Icon(
                Icons.signal_wifi_off,
                size: 12,
                color: DesignColors.warning.withValues(alpha: 0.8),
              )
            else
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: DesignColors.warning.withValues(alpha: 0.8),
                ),
              ),
            const SizedBox(width: 6),

            // 状态文本
            Text(
              statusText,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: DesignColors.warning.withValues(alpha: 0.8),
              ),
            ),
          ],
        );

        // 断网时已显示 Offline，省略详情面板。
        // 点击展开/收起详细重连面板。
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: content,
        );
      },
    );
  }
}
