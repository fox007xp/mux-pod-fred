import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../theme/design_colors.dart';
import 'resize_previews.dart';
import 'resize_result.dart';
import 'resize_shared.dart';

/// herdr 的整终端 resize 对话框（用于 Select Session 的 Resize 入口）。
///
/// 提供与 tmux 的 [ResizeWindowDialog] 相同的操作流程（尺寸输入行 + 预设
/// 按钮组 + Cancel/Resize 按钮）。herdr 修改的是整个终端 = SSH PTY
/// 尺寸，因此不需要窗口网格预览（window / panes）
/// （用户决定：省略网格预览）。标题为 'Resize Terminal'
/// （用户决定：不改文案）。
///
/// 点击预设或输入尺寸时更新 [_cols] / [_rows]，点击 Resize 按钮时
/// 返回 [ResizeResult] 并关闭。通用构建器（[SizeInputRow] /
/// [PresetChips] / [SizePreset]）与 [ResizeWindowDialog] 共用。
class HerdrResizeTerminalDialog extends StatefulWidget {
  /// 当前终端尺寸（cols，以字符单元格为单位）。用作初始值。
  final int currentCols;

  /// 当前终端尺寸（rows，以字符单元格为单位）。用作初始值。
  final int currentRows;

  /// 屏幕逻辑宽度（用于计算 Match Screen 预设）。
  final double screenWidth;

  /// 屏幕逻辑高度（用于计算 Match Screen 预设）。
  final double screenHeight;

  /// 当前字体大小（用于计算 Match Screen 预设）。
  final double fontSize;

  /// 当前字体族（用于计算 Match Screen 预设）。
  final String fontFamily;

  const HerdrResizeTerminalDialog({
    super.key,
    required this.currentCols,
    required this.currentRows,
    required this.screenWidth,
    required this.screenHeight,
    required this.fontSize,
    required this.fontFamily,
  });

  @override
  State<HerdrResizeTerminalDialog> createState() =>
      _HerdrResizeTerminalDialogState();
}

class _HerdrResizeTerminalDialogState extends State<HerdrResizeTerminalDialog> {
  late int _cols;
  late int _rows;

  @override
  void initState() {
    super.initState();
    _cols = widget.currentCols;
    _rows = widget.currentRows;
  }

  List<SizePreset> get _presets => SizePreset.standardSet(
    l10n: context.l10n,
    screenWidth: widget.screenWidth,
    screenHeight: widget.screenHeight,
    fontSize: widget.fontSize,
    fontFamily: widget.fontFamily,
  );

  @override
  Widget build(BuildContext context) {
    return ResizeDialogScaffold(
      title: context.l10n.resizeTerminalTitle,
      cols: _cols,
      rows: _rows,
      onColsChanged: (v) => setState(() => _cols = v),
      onRowsChanged: (v) => setState(() => _rows = v),
      presets: _presets,
      onSelectPreset: (p) => setState(() {
        _cols = p.cols;
        _rows = p.rows;
      }),
      onCancel: () => Navigator.pop(context),
      onConfirm: () =>
          Navigator.pop(context, ResizeResult(cols: _cols, rows: _rows)),
      content: [
        HerdrLayoutPreview(cols: _cols, rows: _rows, l10n: context.l10n),
        const SizedBox(height: 12),
      ],
      footer: Text(
        context.l10n.resizeTerminalDescription,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 11, color: DesignColors.textMuted),
      ),
    );
  }
}
