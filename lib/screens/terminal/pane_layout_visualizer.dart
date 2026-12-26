import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/backend/domain/multiplexer_pane.dart';
import '../../services/tmux/commands/layout.dart';
import '../../theme/design_colors.dart';
import '../../l10n/l10n_ext.dart';
import 'pane_layout_painter.dart';

/// 交互式展示窗格布局的组件
///
/// 可点击选择各窗格，并显示窗格编号。
class PaneLayoutVisualizer extends StatefulWidget {
  final List<MultiplexerPane> panes;
  final String? activePaneId;
  // inventory: LEGACY-0084
  final void Function(String paneId) onPaneSelected;
  final void Function(String paneId, SplitDirection direction)?
  onSplitRequested;

  const PaneLayoutVisualizer({
    super.key,
    required this.panes,
    this.activePaneId,
    required this.onPaneSelected,
    this.onSplitRequested,
  });

  @override
  State<PaneLayoutVisualizer> createState() => PaneLayoutVisualizerState();
}

class PaneLayoutVisualizerState extends State<PaneLayoutVisualizer> {
  /// 处于分割选择模式的窗格 ID（为 null 时正常展示）
  String? _splitModeActivePaneId;

  @override
  Widget build(BuildContext context) {
    if (widget.panes.isEmpty) return const SizedBox.shrink();

    // 计算整个窗口尺寸（覆盖所有窗格的范围）。herdr 的 layout rect
    // 不是从 0 开始（实测 x:26 / y:1），因此把最小坐标归一化为 0
    // （tmux 解析时已从 0 开始，归一化等同于恒等变换）。
    int minLeft = widget.panes.first.left;
    int minTop = widget.panes.first.top;
    int maxRight = 0;
    int maxBottom = 0;
    for (final pane in widget.panes) {
      final right = pane.left + pane.width;
      final bottom = pane.top + pane.height;
      if (pane.left < minLeft) minLeft = pane.left;
      if (pane.top < minTop) minTop = pane.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }

    if (maxRight == 0 || maxBottom == 0) return const SizedBox.shrink();

    // 归一化到 0 起点后的整体尺寸
    maxRight -= minLeft;
    maxBottom -= minTop;

    // 计算宽高比
    final aspectRatio = maxRight / maxBottom;

    return Container(
      padding: const EdgeInsets.all(16),
      child: AspectRatio(
        aspectRatio: aspectRatio.clamp(0.5, 3.0),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final containerWidth = constraints.maxWidth;
            final containerHeight = constraints.maxHeight;

            // 计算缩放系数
            final scaleX = containerWidth / maxRight;
            final scaleY = containerHeight / maxBottom;
            const gap = 2.0;

            return Stack(
              children: widget.panes.map((pane) {
                final isActive = pane.id == widget.activePaneId;
                final isSplitMode = _splitModeActivePaneId == pane.id;

                // 根据实际位置和尺寸计算 Rect（已归一化到 0 起点）
                final left = (pane.left - minLeft) * scaleX;
                final top = (pane.top - minTop) * scaleY;
                final width = pane.width * scaleX - gap;
                final height = pane.height * scaleY - gap;

                return Positioned(
                  left: left,
                  top: top,
                  width: width,
                  height: height,
                  child: GestureDetector(
                    key: ValueKey('terminal-pane-layout-${pane.id}'),
                    onTap: () => _handlePaneTap(pane, isActive, width, height),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      decoration: BoxDecoration(
                        color: isActive
                            ? DesignColors.primary.withValues(alpha: 0.3)
                            : Colors.black45,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isActive
                              ? DesignColors.primary
                              : Colors.white.withValues(alpha: 0.3),
                          width: isActive ? 2 : 1,
                        ),
                      ),
                      child: Center(
                        child: _buildPaneContent(
                          pane: pane,
                          isActive: isActive,
                          isSplitMode: isSplitMode,
                          width: width,
                          height: height,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ),
    );
  }

  /// 能容纳行内分割图标的最小尺寸
  static const _minInlineWidth = 80.0;
  static const _minInlineHeight = 60.0;

  void _handlePaneTap(
    MultiplexerPane pane,
    bool isActive,
    double width,
    double height,
  ) {
    if (isActive && widget.onSplitRequested != null) {
      if (width < _minInlineWidth || height < _minInlineHeight) {
        // 小窗格 → 通过模态对话框选择分割方向
        _showSplitDialog(pane);
      } else {
        // 大窗格 → 直接在行内切换分割模式
        setState(() {
          _splitModeActivePaneId = _splitModeActivePaneId == pane.id
              ? null
              : pane.id;
        });
      }
    } else {
      // 点击非活跃窗格 → 选中该窗格
      widget.onPaneSelected(pane.id);
    }
  }

  void _showSplitDialog(MultiplexerPane pane) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(
            context.l10n.termSplitPaneTitle(pane.index),
            style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: CustomPaint(
                  size: const Size(24, 24),
                  painter: SplitRightIconPainter(color: colorScheme.primary),
                ),
                title: Text(context.l10n.termSplitRight),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                onTap: () {
                  Navigator.pop(dialogContext);
                  widget.onSplitRequested!(pane.id, SplitDirection.horizontal);
                },
              ),
              ListTile(
                leading: CustomPaint(
                  size: const Size(24, 24),
                  painter: SplitDownIconPainter(color: colorScheme.primary),
                ),
                title: Text(context.l10n.termSplitDown),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                onTap: () {
                  Navigator.pop(dialogContext);
                  widget.onSplitRequested!(pane.id, SplitDirection.vertical);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.l10n.termCancel),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPaneContent({
    required MultiplexerPane pane,
    required bool isActive,
    required bool isSplitMode,
    required double width,
    required double height,
  }) {
    if (isActive && isSplitMode) {
      // 分割模式：显示图标按钮
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${pane.index}',
            style: GoogleFonts.jetBrainsMono(
              fontSize: width > 60 ? 18 : 14,
              fontWeight: FontWeight.w700,
              color: DesignColors.primary,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildSplitButton(
                key: ValueKey('terminal-split-right-${pane.id}'),
                painter: SplitRightIconPainter(color: DesignColors.primary),
                onTap: () => widget.onSplitRequested!(
                  pane.id,
                  SplitDirection.horizontal,
                ),
              ),
              const SizedBox(width: 8),
              _buildSplitButton(
                key: ValueKey('terminal-split-down-${pane.id}'),
                painter: SplitDownIconPainter(color: DesignColors.primary),
                onTap: () =>
                    widget.onSplitRequested!(pane.id, SplitDirection.vertical),
              ),
            ],
          ),
        ],
      );
    }

    // 通常表示
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '${pane.index}',
          style: GoogleFonts.jetBrainsMono(
            fontSize: width > 60 ? 18 : 14,
            fontWeight: FontWeight.w700,
            color: isActive
                ? DesignColors.primary
                : Colors.white.withValues(alpha: 0.7),
          ),
        ),
        if (isActive &&
            widget.onSplitRequested != null &&
            width > 60 &&
            height > 40) ...[
          const SizedBox(height: 2),
          Text(
            context.l10n.termTapToSplit,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 8,
              color: DesignColors.primary.withValues(alpha: 0.7),
            ),
          ),
        ] else if (width > 80 && height > 50) ...[
          const SizedBox(height: 2),
          Text(
            '${pane.width}x${pane.height}',
            style: GoogleFonts.jetBrainsMono(
              fontSize: 9,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSplitButton({
    Key? key,
    required CustomPainter painter,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: DesignColors.primary.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: DesignColors.primary.withValues(alpha: 0.4),
            ),
          ),
          child: CustomPaint(size: const Size(20, 20), painter: painter),
        ),
      ),
    );
  }
}
