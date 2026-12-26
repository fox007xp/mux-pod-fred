import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../providers/settings_provider.dart';

// inventory: SETTINGS-UI-INPUT-002
/// Scroll Send Input 选择对话框（Wheel / Key）。
///
/// RadioListTile 在 Flutter 3.32+ 中已 deprecated，新代码不再使用
/// （Pattern Map D9 方针）。选项改用 ListTile 方式。
Future<void> showScrollSendInputPicker(
  BuildContext context,
  WidgetRef ref,
  String current,
) async {
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final l10n = ctx.l10n;
      return SimpleDialog(
        title: Text(l10n.settingsScrollSendInput),
        children: [
          _buildScrollSendOption(
            ctx,
            'wheel',
            l10n.settingsScrollSendPickWheel,
            l10n.settingsScrollSendPickWheelDesc,
            current,
          ),
          _buildScrollSendOption(
            ctx,
            'key',
            l10n.settingsScrollSendPickKey,
            l10n.settingsScrollSendPickKeyDesc,
            current,
          ),
        ],
      );
    },
  );
  if (result != null) {
    await ref.read(settingsProvider.notifier).setScrollSendInput(result);
  }
}

/// Scroll Send Input 对话框的选项（高亮选中项 + 显示勾选）。
Widget _buildScrollSendOption(
  BuildContext context,
  String value,
  String label,
  String description,
  String currentValue,
) {
  final selected = value == currentValue;
  return ListTile(
    title: Text(label),
    subtitle: Text(description),
    selected: selected,
    trailing: selected ? const Icon(Icons.check) : null,
    onTap: () => Navigator.pop(context, value),
  );
}
