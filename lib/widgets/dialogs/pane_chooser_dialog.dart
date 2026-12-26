import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';
import '../../services/backend/domain/multiplexer_pane.dart';
import '../../theme/design_colors.dart';

// ====================================================================
// PaneChooserDialog（tmux 与 herdr 共用的目标窗格选择弹窗）
// ====================================================================

/// 以图形化方式选择要调整大小的目标窗格的通用对话框。
///
/// 基于 [MultiplexerPane] 构建，因此 tmux 与 herdr 两种后端都能复用
/// （方案 A：消除两套实现带来的绘制偏差与行为分歧、R6）。
/// 将旧的 `_ResizePaneChooserDialog`（依赖 TmuxPane）与旧的 `_PaneLayoutVisualizer`
/// 的 0 起点归一化方法（减去最小值）泛化为通用实现。
///
/// - 0 起点归一化：herdr 的坐标并非从 0 开始（实测 x:26 / y:1），因此
/// 绘制时统一减去所有窗格的最小 minLeft / minTop。
/// - 初始选中顺序：[initialPaneId] → 列表中的活动项（`pane.active`）→ `panes.first`
/// （条件 10 的回退链）。若三者均不匹配则不选中任何项。
/// - 标签：若 [labelBuilder] 非 null 则使用其返回值（如 herdr 显示 cwd）；
/// 返回 null 时回退为 `'Pane N'`（按索引显示，条件 9）。
/// - 选中信息格式为 `'Selected: Pane N (WxH)'`（与 tmux 文案一致，H-6）。
/// - 未选中或列表为空时禁用 Resize 按钮（沿用原 tmux L7501 的先例）。
/// - [onResize] 仅在存在选中项时触发；失败不抛异常直接返回；同步执行，
/// 副作用仅限于调用传入的回调函数。
class PaneChooserDialog extends StatefulWidget {
  /// 候选窗格列表（允许为空：此时隐藏网格并禁用 Resize）。
  final List<MultiplexerPane> panes;

  /// 初始选中窗格的 ID（可为 null；不在列表时应用回退链）。
  final String? initialPaneId;

  /// 生成窗格显示标签的构建函数（为 null 时显示 `'Pane N'`）。
  /// 若返回 null 或空字符串，同样回退为 `'Pane N'`。
  final String? Function(MultiplexerPane pane)? labelBuilder;

  /// 以选中窗格 ID 为参数调用的回调（仅在点击 Resize 按钮时触发）。
  final void Function(String paneId) onResize;

  const PaneChooserDialog({
    super.key,
    required this.panes,
    this.initialPaneId,
    this.labelBuilder,
    required this.onResize,
  });

  @override
  State<PaneChooserDialog> createState() => _PaneChooserDialogState();
}

class _PaneChooserDialogState extends State<PaneChooserDialog> {
  String? _selectedPaneId;

  @override
  void initState() {
    super.initState();
    _selectedPaneId = _resolveInitialSelection();
  }

  /// 初始选中回退链（条件 10）：
  /// [initialPaneId]（若存在于列表中）→ 列表中的活动窗格 → panes.first。
  String? _resolveInitialSelection() {
    if (widget.panes.isEmpty) return null;

    final initial = widget.initialPaneId;
    if (initial != null) {
      for (final pane in widget.panes) {
        if (pane.id == initial) return pane.id;
      }
    }
    for (final pane in widget.panes) {
      if (pane.active) return pane.id;
    }
    return widget.panes.first.id;
  }

  MultiplexerPane? get _selectedPane {
    final id = _selectedPaneId;
    if (id == null) return null;
    for (final pane in widget.panes) {
      if (pane.id == id) return pane;
    }
    return null;
  }

  /// 标签生成（条件 9）：取 labelBuilder 的结果，或回退为按索引的 `'Pane N'`。
  String _labelFor(MultiplexerPane pane) {
    final custom = widget.labelBuilder?.call(pane);
    if (custom != null && custom.isNotEmpty) return custom;
    return context.l10n.termPaneLabel(pane.index);
  }

  /// 尺寸文本（width/height <= 0 的未知尺寸窗格显示「未知尺寸」提示、E1）。
  String _sizeLabel(MultiplexerPane pane) {
    if (pane.width <= 0 || pane.height <= 0) {
      return context.l10n.paneChooserSizeUnknown;
    }
    return '${pane.width}x${pane.height}';
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedPane;

    return AlertDialog(
      backgroundColor: DesignColors.surfaceDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(
        context.l10n.paneChooserTitle,
        style: const TextStyle(color: DesignColors.textPrimary),
      ),
      content: SizedBox(
        width: MediaQuery.of(context).size.width * 0.8,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 窗格布局的网格预览（空列表时隐藏）
              _buildSelectablePaneGrid(),
              const SizedBox(height: 12),
              // 当前选中的窗格信息
              if (selected != null)
                Text(
                  context.l10n.paneChooserSelected(
                    _labelFor(selected),
                    _sizeLabel(selected),
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    color: DesignColors.textSecondary,
                  ),
                )
              else if (widget.panes.isNotEmpty)
                Text(
                  context.l10n.paneChooserTapToSelect,
                  style: const TextStyle(
                    fontSize: 13,
                    color: DesignColors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.paneChooserCancel),
        ),
        FilledButton(
          // 未选中或空列表时禁用（沿用原 tmux L7501 的先例）
          onPressed: selected != null
              ? () => widget.onResize(selected.id)
              : null,
          style: FilledButton.styleFrom(backgroundColor: DesignColors.primary),
          child: Text(context.l10n.paneChooserResize),
        ),
      ],
    );
  }

  Widget _buildSelectablePaneGrid() {
    if (widget.panes.isEmpty) return const SizedBox.shrink();

    // 归一化为从 0 开始的坐标（减去所有窗格的最小坐标，方式同原 L6527-6547）。
    // herdr 的布局坐标并非从 0 开始（实测 x:26 / y:1），因此减去最小值后再绘制
    // （tmux 本身从 0 开始，归一化相当于恒等操作）。
    var minLeft = widget.panes.first.left;
    var minTop = widget.panes.first.top;
    var maxRight = 0;
    var maxBottom = 0;
    for (final pane in widget.panes) {
      final right = pane.left + pane.width;
      final bottom = pane.top + pane.height;
      if (pane.left < minLeft) minLeft = pane.left;
      if (pane.top < minTop) minTop = pane.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }

    maxRight -= minLeft;
    maxBottom -= minTop;
    if (maxRight == 0) maxRight = 1;
    if (maxBottom == 0) maxBottom = 1;

    return Container(
      height: 150,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: DesignColors.canvasDark,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DesignColors.borderDark),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const pad = 4.0;
          final areaW = constraints.maxWidth - pad * 2;
          final areaH = constraints.maxHeight - pad * 2;
          final scaleX = areaW / maxRight;
          final scaleY = areaH / maxBottom;

          return Padding(
            padding: const EdgeInsets.all(pad),
            child: Stack(
              children: [
                SizedBox(width: areaW, height: areaH),
                ...widget.panes.map((pane) {
                  final isSelected = pane.id == _selectedPaneId;
                  // 根据归一化后的坐标与尺寸计算 Rect
                  final left = (pane.left - minLeft) * scaleX;
                  final top = (pane.top - minTop) * scaleY;
                  final width = (pane.width * scaleX).clamp(20.0, areaW - left);
                  final height = (pane.height * scaleY).clamp(
                    14.0,
                    areaH - top,
                  );

                  return Positioned(
                    left: left,
                    top: top,
                    width: width,
                    height: height,
                    child: GestureDetector(
                      key: ValueKey('terminal-resize-pane-${pane.id}'),
                      onTap: () => setState(() => _selectedPaneId = pane.id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? DesignColors.primary.withValues(alpha: 0.25)
                              : DesignColors.surfaceDark,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: isSelected
                                ? DesignColors.primary
                                : DesignColors.borderDark,
                            width: isSelected ? 2 : 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Text(
                              '${pane.index}\n${_sizeLabel(pane)}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 10,
                                color: isSelected
                                    ? DesignColors.primary
                                    : DesignColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          );
        },
      ),
    );
  }
}
