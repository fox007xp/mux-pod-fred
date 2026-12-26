import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';

/// 通信错误面板（固定在页面底部）。
///
/// 带红色边框的圆角面板。标题行包含错误提示与详情展开开关、
/// 立即重连按钮和关闭按钮。折叠时仅显示标题行，
/// 展开后可滚动查看正文与异常详情。
///
/// 展开/折叠状态由父级持有（[expanded] / [onToggleExpanded]），
/// 面板自身只负责绘制。
class CommErrorPanel extends StatelessWidget {
  /// 展开时显示的正文（例如连接断开说明）。
  final String body;

  final String title;

  /// 展开时显示的异常详情。
  final String detail;

  /// 当前是否已展开显示异常详情。
  final bool expanded;

  /// 点击详情展开开关的处理。
  final VoidCallback onToggleExpanded;

  /// 点击「立即重连」的处理。
  final VoidCallback onRetry;

  /// "编辑服务器"点击处理（仅认证失败时传入；null 时不显示该动作）。
  final VoidCallback? onEditServer;

  /// 点击关闭按钮的处理。
  final VoidCallback onClose;

  const CommErrorPanel({
    super.key,
    required this.body,
    required this.title,
    required this.detail,
    required this.expanded,
    required this.onToggleExpanded,
    required this.onRetry,
    this.onEditServer,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('comm_error_panel'),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF15161C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: DesignColors.error, width: 1.2),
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
          // 标题行：错误提示图标与文字 [展开箭头] ... 立即重连 [关闭]
          Row(
            children: [
              // 标题 + 详情展开开关（提供较大的点击热区）
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggleExpanded,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: DesignColors.error,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                          color: DesignColors.textSecondary,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // 编辑服务器（仅认证失败时显示）
              if (onEditServer != null) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onEditServer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      context.l10n.termEditServer,
                      style: TextStyle(
                        color: DesignColors.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              // 立即重连
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onRetry,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    context.l10n.termReconnectNow,
                    style: TextStyle(
                      color: DesignColors.warning,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 关闭按钮
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onClose,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    color: DesignColors.textSecondary,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
          if (expanded) ...[
            const Divider(color: DesignColors.borderDark, height: 20),
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(
                  '$body\n$detail',
                  style: const TextStyle(
                    color: DesignColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
