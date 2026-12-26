import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';

/// 点击 OSC 8 链接时的确认弹窗（🤝#3 · Issue #61）。
///
/// 用 [SelectableText] 显示完整 URL，让用户在打开前核对或复制
/// （用于防范误触与钓鱼，即显示文本与实际 href 不一致的风险）。
///
/// 返回值约定（§L4 弹窗说明）：
/// - `true` = 用户确认「打开」
/// - `false` = 用户点击「取消」或点击弹窗外区域关闭
/// - 不抛异常（异步执行，副作用仅为弹出模态框）
Future<bool> confirmExternalLink(BuildContext context, Uri uri) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(context.l10n.termLinkConfirmTitle),
      content: SelectableText(uri.toString()),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(context.l10n.termLinkConfirmCancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(context.l10n.termLinkConfirmOpen),
        ),
      ],
    ),
  );
  return result ?? false;
}
