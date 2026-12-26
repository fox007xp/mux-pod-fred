import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/backend/domain/multiplexer_pane.dart';
import '../../../services/tmux/tmux_models.dart';
import '../../../services/tmux/tmux_to_domain.dart';
import '../../../theme/design_colors.dart';
import 'pane_resize_simulator.dart';

/// pane 布局的网格预览（resize 对话框之间共用的内部部件）。
///
/// 指定 [previewPaneId] 时，绘制把该 pane 调整为 [previewCols]x[previewRows] 的
/// resize 模拟结果（绝对 cols/rows、
/// [simulatePaneResizeAbsolute]）。tmux / herdr 共用。
///
/// 绘制时归一化到 0 起点（减去所有 pane 的 min，兼容 herdr 的非 0 起点 rect）。
/// [showEstimatedLabel] 为 true 时在右上角显示「估算(estimated)」
/// （条件 8）。尺寸未知（width/height <= 0）的 pane 标注为「尺寸未知」
/// （E1，与 PaneChooserDialog 标注一致）。
///
/// 不打算在包外使用的内部部件（resize 对话框之间共用）。
class PaneGridPreview extends StatelessWidget {
  /// 参与预览的 pane 列表（为空则不显示）。
  final List<MultiplexerPane> allPanes;

  /// 要高亮显示的 pane ID（resize 的目标）。
  final String highlightPaneId;

  /// resize 模拟的目标 pane ID（为 null 则不做模拟）。
  final String? previewPaneId;

  /// 模拟的新字符宽度（仅在与 [previewPaneId] 同时指定时有效）。
  final int? previewCols;

  /// 模拟的新字符高度（仅在与 [previewPaneId] 同时指定时有效）。
  final int? previewRows;

  /// 是否在右上角显示「估算(estimated)」标签（仅 herdr 为 true）。
  final bool showEstimatedLabel;

  /// 已本地化的字符串。
  final AppLocalizations l10n;

  const PaneGridPreview({
    super.key,
    required this.allPanes,
    required this.highlightPaneId,
    this.previewPaneId,
    this.previewCols,
    this.previewRows,
    this.showEstimatedLabel = false,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    if (allPanes.isEmpty) return const SizedBox.shrink();

    // resize 模拟（绝对 cols/rows，与 tmux 同一路径）。
    final List<MultiplexerPane> panes;
    if (previewPaneId != null && previewCols != null && previewRows != null) {
      panes = simulatePaneResizeAbsolute(
        panes: allPanes,
        targetId: previewPaneId!,
        newCols: previewCols!,
        newRows: previewRows!,
      );
    } else {
      panes = allPanes;
    }

    // 归一化到 0 起点（减去所有 pane 的 min，兼容 herdr 的非 0 起点 rect）。
    var minLeft = panes.first.left;
    var minTop = panes.first.top;
    int maxRight = 0;
    int maxBottom = 0;
    for (final p in panes) {
      final right = p.left + p.width;
      final bottom = p.top + p.height;
      if (p.left < minLeft) minLeft = p.left;
      if (p.top < minTop) minTop = p.top;
      if (right > maxRight) maxRight = right;
      if (bottom > maxBottom) maxBottom = bottom;
    }
    maxRight -= minLeft;
    maxBottom -= minTop;
    if (maxRight <= 0) maxRight = 1;
    if (maxBottom <= 0) maxBottom = 1;

    return Container(
      height: 120,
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
                // 估算(estimated) 标签（条件 8，在右上角小字显示）。
                if (showEstimatedLabel)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Text(
                      l10n.resizeEstimated,
                      style: const TextStyle(
                        fontSize: 10,
                        color: DesignColors.textMuted,
                      ),
                    ),
                  ),
                ...panes.map((pane) {
                  final isTarget = pane.id == highlightPaneId;
                  final left = (pane.left - minLeft) * scaleX;
                  final top = (pane.top - minTop) * scaleY;
                  final width = (pane.width * scaleX).clamp(20.0, areaW - left);
                  final height = (pane.height * scaleY).clamp(
                    14.0,
                    areaH - top,
                  );
                  final sizeLabel = (pane.width <= 0 || pane.height <= 0)
                      ? l10n.resizeSizeUnknown
                      : '${pane.width}x${pane.height}';

                  return Positioned(
                    left: left,
                    top: top,
                    width: width,
                    height: height,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isTarget
                            ? DesignColors.primary.withValues(alpha: 0.25)
                            : DesignColors.surfaceDark,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isTarget
                              ? DesignColors.primary
                              : DesignColors.borderDark,
                          width: isTarget ? 2 : 1,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text(
                            '${pane.index}\n$sizeLabel',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 10,
                              color: isTarget
                                  ? DesignColors.primary
                                  : DesignColors.textSecondary,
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

/// 整个窗口的网格预览（用于窗口 resize、内部部件）。
///
/// 由窗口名 + 当前尺寸的 header 与 [PaneGridPreview]（不做模拟、
/// 不高亮）组合而成。
///
/// 不打算在包外使用的内部部件（resize 对话框之间共用）。
class WindowGridPreview extends StatelessWidget {
  /// 要显示的窗口（用于 header 的名称与尺寸）。
  final TmuxWindow window;

  /// 窗口内的 pane 列表（做 domain 转换后传给预览）。
  final List<TmuxPane> panes;

  /// 当前字符宽度（用于 header 显示）。
  final int currentCols;

  /// 当前字符高度（用于 header 显示）。
  final int currentRows;

  /// 已本地化的字符串。
  final AppLocalizations l10n;

  const WindowGridPreview({
    super.key,
    required this.window,
    required this.panes,
    required this.currentCols,
    required this.currentRows,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 120,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: DesignColors.canvasDark,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DesignColors.primary, width: 2),
      ),
      child: Column(
        children: [
          // 窗口 header
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: const BoxDecoration(
              color: DesignColors.surfaceDark,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(6),
              ),
            ),
            child: Text(
              '${window.name}  ${currentCols}x$currentRows',
              style: const TextStyle(
                fontSize: 11,
                color: DesignColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          // pane 布局
          Expanded(
            child: PaneGridPreview(
              l10n: l10n,
              // domain 转换（TmuxPane → MultiplexerPane）。
              allPanes: panes.map((p) => p.toDomain()).toList(),
              highlightPaneId: '', // 窗口 resize 时不高亮窗格
            ),
          ),
        ],
      ),
    );
  }
}

/// 带侧边栏的布局预览（用于 herdr PTY、内部部件）。
///
/// - 整体用**浅蓝色边框**（[DesignColors.primary] width 2）包围
/// - header 显示「**Herdr (PTY)  cols x rows**」（沿用 tmux 的
///   `'${window.name}  ${currentCols}x$currentRows'` 结构）
/// - 主体：外框 = 新 PTY 尺寸（cols x rows）的矩形；**侧边栏**（左端的
///   灰色竖带，约占区域宽度的 15%）与**标签行**（上端的灰色横带，约占区域
///   高度的 10%）显示为灰色，并在边界画**细的浅蓝色线**
/// - 在 pane 显示区域（剩余部分）中央显示「**Panel**」文本（尺寸显示已
///   移到 header，因此 pane 区域只显示 Panel）
///
/// 精确还原宽高依赖 herdr 的显示设置，因此不做
/// （用户决定：外观「差不多像」即可）。cols/rows 很小时
/// 为避免绘制崩坏，侧边栏宽度与标签行高度取比例值与像素最小值中
/// 较大者（最小尺寸守卫）。另外 cols/rows 先 clamp 到最小 1
/// 再绘制（min-1 clamp）。
///
/// 不打算在包外使用的内部部件（resize 对话框之间共用）。
class HerdrLayoutPreview extends StatelessWidget {
  /// 新的字符宽度（clamp 到最小 1 后绘制）。
  final int cols;

  /// 新的字符高度（clamp 到最小 1 后绘制）。
  final int rows;

  /// 已本地化的字符串。
  final AppLocalizations l10n;

  const HerdrLayoutPreview({
    super.key,
    required this.cols,
    required this.rows,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 120,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: DesignColors.canvasDark,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DesignColors.primary, width: 2),
      ),
      child: Column(
        children: [
          // header（与 tmux 的窗口 header 同型）。
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: const BoxDecoration(
              color: DesignColors.surfaceDark,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(6),
              ),
            ),
            child: Text(
              l10n.resizeHerdrPtyHeader(cols, rows),
              style: const TextStyle(
                fontSize: 11,
                color: DesignColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          // 主体预览（侧边栏 + 标签行 + Panel）。
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                const pad = 4.0;
                final areaW = constraints.maxWidth - pad * 2;
                final areaH = constraints.maxHeight - pad * 2;
                // 侧边栏（区域宽度的 15%，最小 24px）与标签行（区域高度的 10%，最小 12px）。
                final sidebarW = (areaW * 0.15).clamp(24.0, areaW * 0.5);
                final tabRowH = (areaH * 0.1).clamp(12.0, areaH * 0.5);
                // 外框：新的 cols x rows 矩形（保持宽高比并居中）。
                final previewCols = cols < 1 ? 1 : cols;
                final previewRows = rows < 1 ? 1 : rows;
                final scale = math.min(
                  areaW / previewCols,
                  areaH / previewRows,
                );
                final previewW = previewCols * scale;
                final previewH = previewRows * scale;
                final offsetX = (constraints.maxWidth - previewW) / 2;
                final offsetY = (constraints.maxHeight - previewH) / 2;
                return Stack(
                  children: [
                    // 外框（pane 显示区域 = 整个 PTY，浅色）。
                    Positioned(
                      left: offsetX,
                      top: offsetY,
                      width: previewW,
                      height: previewH,
                      child: Container(
                        decoration: BoxDecoration(
                          color: DesignColors.primary.withValues(alpha: 0.15),
                          border: Border.all(
                            color: DesignColors.primary.withValues(alpha: 0.5),
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    // 侧边栏：左端的灰色竖带 + 右边界画细的浅蓝色线。
                    Positioned(
                      left: offsetX,
                      top: offsetY,
                      width: sidebarW,
                      height: previewH,
                      child: Container(
                        decoration: BoxDecoration(
                          color: DesignColors.borderDark.withValues(alpha: 0.7),
                          border: Border(
                            right: BorderSide(
                              color: DesignColors.primary,
                              width: 1,
                            ),
                          ),
                          borderRadius: const BorderRadius.horizontal(
                            left: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                    // 标签行：上端的灰色横带 + 下边界画细的浅蓝色线。
                    Positioned(
                      left: offsetX + sidebarW,
                      top: offsetY,
                      width: previewW - sidebarW,
                      height: tabRowH,
                      child: Container(
                        decoration: BoxDecoration(
                          color: DesignColors.borderDark.withValues(alpha: 0.7),
                          border: Border(
                            bottom: BorderSide(
                              color: DesignColors.primary,
                              width: 1,
                            ),
                          ),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                    // pane 显示区域（去掉侧边栏与标签行后的剩余部分）中央显示「Panel」。
                    Positioned(
                      left: offsetX + sidebarW,
                      top: offsetY + tabRowH,
                      width: previewW - sidebarW,
                      height: previewH - tabRowH,
                      child: Center(
                        child: Text(
                          l10n.resizePanelLabel,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: DesignColors.primary.withValues(alpha: 0.7),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
