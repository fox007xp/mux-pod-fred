import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/backend/domain/multiplexer_pane.dart';
import 'pane_resize_simulator.dart';
import 'resize_previews.dart';
import 'resize_result.dart';
import 'resize_shared.dart';

/// herdr pane 的绝对值调整大小对话框（与 tmux 的 [ResizePaneDialog] 结构相同）。
///
/// 根据用户评审，改成与 tmux 相同的「预览 → 警告 → Cols/Rows 数值输入 →
/// 绝对值预设 → Cancel/Resize」结构。方向键、相对量
/// 预设、步进器、当前尺寸显示已删除（用户决定）。
///
/// - 预览用 [simulatePaneResizeAbsolute]（绝对 cols/rows）做概算显示，
///   并标注「概算(estimated)」标签（条件8）。尺寸未知（width/height
///   <= 0）的 pane 标注为「尺寸未知」（E1）。
/// - 警告只在 pane 有 2 个以上时显示（条件4，与 tmux 同级别）。
/// - 返回值是与 tmux 共用的 [ResizeResult]（绝对 cols/rows）。
class HerdrResizePaneDialog extends StatefulWidget {
  /// 用于预览与警告判断的 pane 列表（可为空: 不显示预览、不显示警告）。
  final List<MultiplexerPane> panes;

  /// 要调整大小的 pane ID（例: "w1:p1"）。
  final String targetPaneId;

  /// 当前字符宽度（单元格数，即 pane rect 的 width）。
  final int currentCols;

  /// 当前字符高度（单元格数，即 pane rect 的 height）。
  final int currentRows;

  /// 屏幕逻辑宽度（用于计算 Match Screen 预设）。
  final double screenWidth;

  /// 屏幕逻辑高度（用于计算 Match Screen 预设）。
  final double screenHeight;

  /// 当前字体大小（用于计算 Match Screen 预设）。
  final double fontSize;

  /// 当前字体族（用于计算 Match Screen 预设）。
  final String fontFamily;

  const HerdrResizePaneDialog({
    super.key,
    required this.targetPaneId,
    this.panes = const [],
    this.currentCols = 0,
    this.currentRows = 0,
    this.screenWidth = 0,
    this.screenHeight = 0,
    this.fontSize = 14,
    this.fontFamily = 'monospace',
  });

  @override
  State<HerdrResizePaneDialog> createState() => _HerdrResizePaneDialogState();
}

class _HerdrResizePaneDialogState extends State<HerdrResizePaneDialog> {
  late int _cols;
  late int _rows;

  @override
  void initState() {
    super.initState();
    _cols = widget.currentCols;
    _rows = widget.currentRows;
  }

  /// 绝对值预设（与 tmux 共用，如 80x24）。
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
      title: context.l10n.resizePaneTitle,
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
        // 预览（用绝对 cols/rows 做概算模拟，条件8）。
        // 空列表不显示，尺寸未知的 pane 在卡片内标注「尺寸未知」。
        if (widget.panes.isEmpty)
          const SizedBox.shrink()
        else
          PaneGridPreview(
            l10n: context.l10n,
            allPanes: widget.panes,
            highlightPaneId: widget.targetPaneId,
            previewPaneId: widget.targetPaneId,
            previewCols: _cols,
            previewRows: _rows,
            showEstimatedLabel: true,
          ),
        const SizedBox(height: 12),
        // 警告: 只在 pane 有 2 个以上时显示（条件4，与 tmux 同级别）。
        if (widget.panes.length >= 2)
          WarningBox(message: context.l10n.resizeWarningOtherPanes),
        const SizedBox(height: 12),
      ],
    );
  }
}
