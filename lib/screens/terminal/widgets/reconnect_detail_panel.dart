import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';

/// 重连详情面板（在倒计时显示正下方打开）。
///
/// 头部：spinner + 「重连中」 / 「距离下次重连」「重连尝试次数」
/// 两行 / 分隔线 + 自动重试说明。右上角画出指向倒计时显示的
/// 箭头。剩余秒数每秒更新（通过 [countdown]）。
class ReconnectDetailPanel extends StatelessWidget {
  /// 自动重连等待中的剩余秒数（null = 正在连接）。
  final ValueListenable<int?> countdown;

  /// 重连尝试次数。
  final int attempt;

  /// 是否正在显示（未显示时用静止 spinner 构建，避免 pumpAndSettle
  /// 永远不结束）。
  final bool visible;
  final double arrowRight;
  final double width;

  /// "立即重连"点击处理（不等退避，马上重连）。
  final VoidCallback onRetryNow;

  const ReconnectDetailPanel({
    super.key,
    required this.countdown,
    required this.attempt,
    required this.visible,
    required this.onRetryNow,
    this.arrowRight = 44,
    this.width = 264,
  });

  @override
  Widget build(BuildContext context) {
    const panelColor = Color(0xFF15161C);
    final remaining = countdown.value ?? 0;
    return ValueListenableBuilder<int?>(
      valueListenable: countdown,
      builder: (context, currentRemaining, _) {
        final seconds = currentRemaining ?? remaining;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: width,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                color: panelColor,
                border: Border.all(color: DesignColors.borderDark),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 14,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 头部：spinner + 重连中（未显示时用静止 spinner 构建，
                  // 避免 pumpAndSettle 永远不结束）
                  Row(
                    children: [
                      if (visible)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: DesignColors.warning,
                          ),
                        )
                      else
                        const SizedBox(width: 14, height: 14),
                      const SizedBox(width: 8),
                      Text(
                        context.l10n.termReconnectingPanelTitle,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _panelRow(
                    context,
                    context.l10n.termNextReconnectLabel,
                    context.l10n.termSecondsValue(seconds),
                  ),
                  _panelRow(
                    context,
                    context.l10n.termAttemptsLabel,
                    context.l10n.termAttemptsValue(attempt),
                  ),
                  const Divider(
                    height: 18,
                    thickness: 0.8,
                    color: DesignColors.borderDark,
                  ),
                  Text(
                    context.l10n.termAutoRetryNote,
                    style: const TextStyle(
                      color: DesignColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 10),
                  // "立即重连"：跳过退避等待。
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: onRetryNow,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: DesignColors.warning,
                        side: const BorderSide(color: DesignColors.warning),
                        minimumSize: const Size.fromHeight(36),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        context.l10n.termReconnectNow,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 指向倒计时显示的箭头
            Positioned(
              right: arrowRight,
              top: 3,
              child: RotationTransition(
                turns: const AlwaysStoppedAnimation(0.125),
                child: Container(width: 14, height: 14, color: panelColor),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 面板内的「标签 ... 值」行。
  Widget _panelRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: DesignColors.textSecondary,
                fontSize: 13,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
