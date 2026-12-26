import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_ext.dart';
import '../../../services/terminal/font_calculator.dart';
import '../../../theme/design_colors.dart';

/// 预设尺寸常量定义
class SizePreset {
  final String label;
  final int cols;
  final int rows;
  const SizePreset({
    required this.label,
    required this.cols,
    required this.rows,
  });

  /// 生成 4 种标准预设尺寸（80x24 / 120x40 / 160x50 / 匹配屏幕）。
  ///
  /// 旧 resize_dialog.dart 里各弹窗的 `_presets` getter（完全照搬原先 4 处
  /// 复制粘贴部分）原样 1:1 迁移而来。Match Screen
  /// 通过 [FontCalculator.calculateMaxCols] / [FontCalculator.calculateMaxRows]
  /// 计算得出，包含运算顺序和钳制规则都与原实现结果完全一致。
  static List<SizePreset> standardSet({
    required AppLocalizations l10n,
    required double screenWidth,
    required double screenHeight,
    required double fontSize,
    required String fontFamily,
  }) {
    final matchCols = FontCalculator.calculateMaxCols(
      screenWidth: screenWidth,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
    final matchRows = FontCalculator.calculateMaxRows(
      screenHeight: screenHeight,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
    return [
      SizePreset(label: l10n.resizePresetStandard, cols: 80, rows: 24),
      SizePreset(label: l10n.resizePresetWide, cols: 120, rows: 40),
      SizePreset(label: l10n.resizePresetFullHd, cols: 160, rows: 50),
      SizePreset(
        label: l10n.resizePresetMatchScreen(matchCols, matchRows),
        cols: matchCols,
        rows: matchRows,
      ),
    ];
  }
}

/// Cols / Rows 数值输入行（resize 对话框之间共用的内部组件）。
///
/// 不供包外使用的内部组件（在 resize 对话框之间共享）。
class SizeInputRow extends StatelessWidget {
  /// 已本地化的字符串。
  final AppLocalizations l10n;

  /// 当前列数（Cols）值。
  final int cols;

  /// 当前行数（Rows）值。
  final int rows;

  /// Cols 变更回调。
  final ValueChanged<int> onColsChanged;

  /// Rows 变更回调。
  final ValueChanged<int> onRowsChanged;

  const SizeInputRow({
    super.key,
    required this.l10n,
    required this.cols,
    required this.rows,
    required this.onColsChanged,
    required this.onRowsChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _NumberInput(
            label: l10n.resizeCols,
            value: cols,
            onChanged: onColsChanged,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _NumberInput(
            label: l10n.resizeRows,
            value: rows,
            onChanged: onRowsChanged,
          ),
        ),
      ],
    );
  }
}

/// 单个数值输入控件（标签 + ◀ 数值 ▶）
///
/// 步进器的钳制范围沿用旧 `_buildNumberInput` 的默认值
/// （min=10 / max=500）原样使用。
class _NumberInput extends StatelessWidget {
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  const _NumberInput({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: DesignColors.textSecondary,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: DesignColors.inputDark,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: DesignColors.borderDark),
          ),
          child: Row(
            children: [
              _StepButton(
                icon: Icons.chevron_left,
                onPressed: value > 10
                    ? () => onChanged((value - 1).clamp(10, 500))
                    : null,
              ),
              Expanded(
                child: Text(
                  '$value',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: DesignColors.textPrimary,
                  ),
                ),
              ),
              _StepButton(
                icon: Icons.chevron_right,
                onPressed: value < 500
                    ? () => onChanged((value + 1).clamp(10, 500))
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 步进加减按钮（◀ / ▶）
class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;

  const _StepButton({required this.icon, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 20),
      onPressed: onPressed,
      color: DesignColors.textSecondary,
      disabledColor: DesignColors.textMuted,
      splashRadius: 18,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
    );
  }
}

/// 预设尺寸 Chip 按钮组（resize 对话框共用的内部组件）。
///
/// 不供包外使用的内部组件（在 resize 对话框之间共享）。
class PresetChips extends StatelessWidget {
  /// 可供选择的预设尺寸列表。
  final List<SizePreset> presets;

  /// 预设项选中回调。
  final ValueChanged<SizePreset> onSelect;

  const PresetChips({super.key, required this.presets, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: presets.map((preset) {
        return ActionChip(
          label: Text(
            preset.label,
            style: const TextStyle(
              fontSize: 11,
              color: DesignColors.textPrimary,
            ),
          ),
          backgroundColor: DesignColors.keyBackground,
          side: const BorderSide(color: DesignColors.borderDark),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          onPressed: () => onSelect(preset),
        );
      }).toList(),
    );
  }
}

/// 警告提示文字组件（resize 对话框共享的内部组件）。
///
/// 不供包外使用的内部组件（在 resize 对话框之间共享）。
class WarningBox extends StatelessWidget {
  /// 警告提示正文内容。
  final String message;

  const WarningBox({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: DesignColors.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: DesignColors.warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: DesignColors.warning,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 12, color: DesignColors.warning),
            ),
          ),
        ],
      ),
    );
  }
}

/// resize 对话框通用骨架（resize 对话框间共享的内部组件）。
///
/// AlertDialog 骨架（backgroundColor / radius 12 / title 样式与 content
/// width 80% + SingleChildScrollView + Column(stretch)）以及 Cols/Rows 输入行、
/// 组合预设 chip 与 Cancel/Resize 按钮。4 个对话框通用的
/// 在此处消化原复制粘贴逻辑（在行为不变范围内）。
///
/// [content] 是预览、警告等上部内容，**间距（`SizedBox(height:
/// 12)`）由调用方显式包含**传入（直接传当前的 Column children）。
/// 由此连无警告情况下的纵向间距（当前预览与输入框之间 24px）也一并
/// 确保像素级 1:1 对齐。骨架部分在 content 后紧跟输入行与按钮组
/// 依次排列，若 [footer]（仅 HerdrResizeTerminalDialog 的说明文字）非空则
/// 以 8px 间距追加到末尾。
///
/// 不供包外使用的内部组件（在 resize 对话框之间共享）。
class ResizeDialogScaffold extends StatelessWidget {
  /// AlertDialog 标题（l10n 字符串）。
  final String title;

  /// 当前列数（Cols）值。
  final int cols;

  /// 当前行数（Rows）值。
  final int rows;

  /// Cols 变更回调。
  final ValueChanged<int> onColsChanged;

  /// Rows 变更回调。
  final ValueChanged<int> onRowsChanged;

  /// 预设列表（由对话框侧通过 [SizePreset.standardSet] 生成）。
  final List<SizePreset> presets;

  /// 预设项选中回调。
  final ValueChanged<SizePreset> onSelectPreset;

  /// 点击 Cancel 时的回调（与原来一样执行 Navigator.pop(context)）。
  final VoidCallback onCancel;

  /// 点击 Resize 时的回调（与原来一致，
  /// Navigator.pop(context, ResizeResult(...))）。
  final VoidCallback onConfirm;

  /// 是否启用 Resize 按钮（ResizeWindowDialog：supportsResizeWindow
  /// 传 false 时禁用）。
  final bool confirmEnabled;

  /// 预览、警告等上部内容（间距 SizedBox 由调用方显式传入）。
  final List<Widget> content;

  /// 底部说明文字（仅 HerdrResizeTerminalDialog 显示，留 8px 间距）。
  final Widget? footer;

  const ResizeDialogScaffold({
    super.key,
    required this.title,
    required this.cols,
    required this.rows,
    required this.onColsChanged,
    required this.onRowsChanged,
    required this.presets,
    required this.onSelectPreset,
    required this.onCancel,
    required this.onConfirm,
    this.confirmEnabled = true,
    this.content = const [],
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final footerWidget = footer;
    return AlertDialog(
      backgroundColor: DesignColors.surfaceDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(
        title,
        style: const TextStyle(color: DesignColors.textPrimary),
      ),
      content: SizedBox(
        width: MediaQuery.of(context).size.width * 0.8,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...content,
              SizeInputRow(
                l10n: context.l10n,
                cols: cols,
                rows: rows,
                onColsChanged: onColsChanged,
                onRowsChanged: onRowsChanged,
              ),
              const SizedBox(height: 12),
              PresetChips(presets: presets, onSelect: onSelectPreset),
              if (footerWidget != null) ...[
                const SizedBox(height: 8),
                footerWidget,
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: onCancel, child: Text(context.l10n.resizeCancel)),
        FilledButton(
          onPressed: confirmEnabled ? onConfirm : null,
          style: FilledButton.styleFrom(backgroundColor: DesignColors.primary),
          child: Text(context.l10n.resizeConfirm),
        ),
      ],
    );
  }
}
