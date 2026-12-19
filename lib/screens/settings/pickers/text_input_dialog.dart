import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';

/// テキスト入力ダイアログ（任意文字列）。
Future<void> showTextInputDialog(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required String currentValue,
  String? hint,
  required void Function(String) onSave,
}) async {
  final l10n = context.l10n;
  final controller = TextEditingController(text: currentValue);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        decoration: InputDecoration(
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () {
            onSave(controller.text.trim());
            Navigator.pop(ctx);
          },
          child: Text(l10n.commonSave),
        ),
      ],
    ),
  );
}

/// 数値入力ダイアログ。
///
/// [min] / [max] 是允许范围，要么都传要么都不传。解析失败时对话框不关闭，
/// 显示错误提示；超出范围时按 clamp 后的值调用 [onSave]，对话框不关闭并提示允许范围。
Future<void> showNumberInputDialog(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required int currentValue,
  required void Function(int) onSave,
  int? min,
  int? max,
}) async {
  assert((min == null) == (max == null));
  final l10n = context.l10n;
  final controller = TextEditingController(text: currentValue.toString());
  String? errorText;
  String? helperText;
  showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            errorText: errorText,
            helperText: helperText,
            // 手机上对话框内容区只有约 200dp 宽，范围提示要占两三行
            helperMaxLines: 3,
            errorMaxLines: 3,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () {
              final v = int.tryParse(controller.text.trim());
              final lower = min;
              final upper = max;
              if (v == null) {
                setState(() {
                  errorText = l10n.settingsNumberInvalid;
                  helperText = null;
                });
                return;
              }
              if (lower != null && upper != null && (v < lower || v > upper)) {
                final clamped = v.clamp(lower, upper);
                onSave(clamped);
                controller.text = clamped.toString();
                setState(() {
                  errorText = null;
                  helperText = l10n.settingsNumberOutOfRange(
                    lower,
                    upper,
                    clamped,
                  );
                });
                return;
              }
              onSave(v);
              Navigator.pop(ctx);
            },
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    ),
  );
}
