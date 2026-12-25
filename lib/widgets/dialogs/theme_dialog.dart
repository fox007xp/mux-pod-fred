// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';

/// テーマ選択ダイアログ（'system' / 'dark' / 'light' を返す）
class ThemeDialog extends StatelessWidget {
  final String themeMode;

  const ThemeDialog({super.key, required this.themeMode});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.themeTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RadioListTile<String>(
            title: Text(l10n.themeSystem),
            value: 'system',
            groupValue: themeMode,
            onChanged: (value) {
              if (value != null) {
                Navigator.pop(context, value);
              }
            },
          ),
          RadioListTile<String>(
            title: Text(l10n.themeDark),
            value: 'dark',
            groupValue: themeMode,
            onChanged: (value) {
              if (value != null) {
                Navigator.pop(context, value);
              }
            },
          ),
          RadioListTile<String>(
            title: Text(l10n.themeLight),
            value: 'light',
            groupValue: themeMode,
            onChanged: (value) {
              if (value != null) {
                Navigator.pop(context, value);
              }
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
      ],
    );
  }
}
