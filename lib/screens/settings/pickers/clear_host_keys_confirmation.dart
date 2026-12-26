import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/keychain/secure_storage.dart';

/// 清除全部 SSH 主机密钥指纹（带确认）。
///
/// 服务器主机密钥变更或本地存储损坏时的恢复手段。
/// 比清空整个应用数据更轻量，下次连接时可重新确认主机密钥。
Future<void> confirmClearHostKeys(BuildContext context) async {
  final l10n = context.l10n;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.settingsClearHostKeysDialogTitle),
      content: Text(l10n.settingsClearHostKeysDialogBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.settingsClearHostKeysCancelAction),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.settingsClearHostKeysConfirmAction),
        ),
      ],
    ),
  );
  if (confirmed != true) return;

  // 删除逻辑放在 mounted 检查之前执行：即使页面已关闭，已确认过的删除
  // 操作意图仍然执行到底，mounted 检查只用来保护 SnackBar 提示。
  String message;
  try {
    await SecureStorageService().deleteAllHostKeyFingerprints();
    message = l10n.settingsClearHostKeysDone;
  } catch (e) {
    // 异常细节（类型与内容）不展示给用户，只写入日志。
    // SnackBar 使用 l10n 的固定文案显示。
    debugPrint('clearAllHostKeys failed: $e');
    message = l10n.settingsClearHostKeysFailed;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
