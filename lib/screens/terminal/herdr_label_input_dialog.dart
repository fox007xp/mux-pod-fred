import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/design_colors.dart';
import '../../l10n/l10n_ext.dart';

/// herdr 的 pane / tab 标签输入对话框（Q-02/Q-05：开放 rename）。
///
/// 与 tmux 的 RenameWindowDialog 不同，herdr 的标签是自由字符串
/// （没有 `[a-zA-Z0-9_-]` 约束与重复检查），因此做成通用文本输入
/// 对话框，pane（`herdr pane rename`）与 tab（`herdr tab rename`）
/// 共用。空输入（trim 后）无效。
class HerdrLabelInputDialog extends StatefulWidget {
  /// 对话框标题（'Rename Pane' / 'Rename Tab'）。
  final String title;

  /// 输入框的标签（'Pane Label' / 'Tab Label'）。
  final String labelText;

  /// 输入框的提示（可选）。
  final String? hintText;

  /// 初始值（tab 为当前标签；pane 在 domain 中没有标签，故为空）。
  final String initialValue;

  /// 确认按钮文案（'Rename'）。
  final String confirmLabel;

  /// 是否允许空输入（trim 后）（默认 false = 保持 rename 不允许空值的行为。
  /// 仅 create 为 true，允许「空 = 默认名」，只施加 100 字符限制）。
  final bool allowEmpty;

  const HerdrLabelInputDialog({
    super.key,
    required this.title,
    required this.labelText,
    this.hintText,
    this.initialValue = '',
    required this.confirmLabel,
    this.allowEmpty = false,
  });

  @override
  State<HerdrLabelInputDialog> createState() => HerdrLabelInputDialogState();
}

class HerdrLabelInputDialogState extends State<HerdrLabelInputDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String? _validateLabel(String? value) {
    final text = value ?? '';
    if (!widget.allowEmpty && text.trim().isEmpty) {
      return context.l10n.termLabelCannotBeEmpty;
    }
    if (text.length > 100) {
      return context.l10n.termLabelTooLong;
    }
    return null;
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.pop(context, _nameController.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        widget.title,
        style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
      ),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _nameController,
          autofocus: true,
          maxLength: 100,
          decoration: InputDecoration(
            labelText: widget.labelText,
            hintText: widget.hintText,
            hintStyle: GoogleFonts.jetBrainsMono(
              fontSize: 14,
              color: isDark
                  ? DesignColors.textMuted
                  : DesignColors.textMutedLight,
            ),
            filled: true,
            fillColor: isDark
                ? DesignColors.inputDark
                : DesignColors.inputLight,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colorScheme.primary),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: DesignColors.error),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: DesignColors.error),
            ),
          ),
          style: GoogleFonts.jetBrainsMono(fontSize: 14),
          validator: _validateLabel,
          onFieldSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.termCancel),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
