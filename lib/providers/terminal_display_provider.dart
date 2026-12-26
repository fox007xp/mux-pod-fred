import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/terminal/font_calculator.dart';
import '../services/tmux/tmux_models.dart';

import 'settings_provider.dart';

// inventory: PROV-DISP-001
/// 终端显示状态
///
/// 管理字体大小、滚动状态、缩放状态。
class TerminalDisplayState {
  // inventory: PROV-DISP-002
  // inventory: LEGACY-0184
  /// pane 的宽度（字符数）
  final int paneWidth;

  // inventory: PROV-DISP-003
  // inventory: LEGACY-0185
  /// pane 的高度（行数）
  final int paneHeight;

  // inventory: PROV-DISP-004
  // inventory: LEGACY-0186
  /// 可用屏幕宽度（像素）
  final double screenWidth;

  // inventory: PROV-DISP-005
  // inventory: LEGACY-0187
  /// 可用屏幕高度（像素）
  final double screenHeight;

  // inventory: PROV-DISP-006
  // inventory: LEGACY-0188
  /// 计算出的字体大小
  final double calculatedFontSize;

  // inventory: PROV-DISP-007
  // inventory: LEGACY-0189
  /// 是否需要水平滚动
  final bool needsHorizontalScroll;

  // inventory: PROV-DISP-008
  // inventory: LEGACY-0190
  /// 水平滚动位置
  final double horizontalScrollOffset;

  const TerminalDisplayState({
    this.paneWidth = 80,
    this.paneHeight = 24,
    this.screenWidth = 0.0,
    this.screenHeight = 0.0,
    this.calculatedFontSize = 14.0,
    this.needsHorizontalScroll = false,
    this.horizontalScrollOffset = 0.0,
  });

  // inventory: PROV-DISP-009
  // inventory: LEGACY-0191
  TerminalDisplayState copyWith({
    int? paneWidth,
    int? paneHeight,
    double? screenWidth,
    double? screenHeight,
    double? calculatedFontSize,
    bool? needsHorizontalScroll,
    double? horizontalScrollOffset,
  }) {
    return TerminalDisplayState(
      paneWidth: paneWidth ?? this.paneWidth,
      paneHeight: paneHeight ?? this.paneHeight,
      screenWidth: screenWidth ?? this.screenWidth,
      screenHeight: screenHeight ?? this.screenHeight,
      calculatedFontSize: calculatedFontSize ?? this.calculatedFontSize,
      needsHorizontalScroll:
          needsHorizontalScroll ?? this.needsHorizontalScroll,
      horizontalScrollOffset:
          horizontalScrollOffset ?? this.horizontalScrollOffset,
    );
  }

  // inventory: PROV-DISP-010
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TerminalDisplayState &&
          runtimeType == other.runtimeType &&
          paneWidth == other.paneWidth &&
          paneHeight == other.paneHeight &&
          screenWidth == other.screenWidth &&
          screenHeight == other.screenHeight &&
          calculatedFontSize == other.calculatedFontSize &&
          needsHorizontalScroll == other.needsHorizontalScroll &&
          horizontalScrollOffset == other.horizontalScrollOffset;

  @override
  // inventory: LEGACY-0192
  int get hashCode => Object.hash(
    paneWidth,
    paneHeight,
    screenWidth,
    screenHeight,
    calculatedFontSize,
    needsHorizontalScroll,
    horizontalScrollOffset,
  );
}

// inventory: PROV-DISP-011
/// 管理终端显示状态的 Notifier
class TerminalDisplayNotifier extends Notifier<TerminalDisplayState> {
  @override
  // inventory: PROV-DISP-012
  // inventory: LEGACY-0193
  TerminalDisplayState build() => const TerminalDisplayState();

  // inventory: PROV-DISP-013
  // inventory: LEGACY-0194
  /// 更新 pane 信息
  ///
  /// 选中 pane 时调用，重新计算字体大小。
  void updatePane(TmuxPane pane) {
    // 重置滚动位置
    state = state.copyWith(
      paneWidth: pane.width,
      paneHeight: pane.height,
      horizontalScrollOffset: 0.0, // 同时重置滚动位置
    );
    // inventory: PROV-DISP-017
    _recalculateFontSize();
  }

  // inventory: PROV-DISP-014
  // inventory: LEGACY-0195
  /// 更新屏幕宽度
  ///
  /// 由 LayoutBuilder 调用。
  void updateScreenWidth(double width) {
    if (state.screenWidth == width) return; // 无变化时不做任何处理
    state = state.copyWith(screenWidth: width);
    _recalculateFontSize();
  }

  // inventory: PROV-DISP-015
  // inventory: LEGACY-0196
  /// 更新屏幕尺寸
  ///
  /// 由 LayoutBuilder 同时更新宽度和高度。
  void updateScreenSize(double width, double height) {
    state = state.copyWith(screenWidth: width, screenHeight: height);
    _recalculateFontSize();
    // inventory: PROV-DISP-018
    _updateScrollRequirement();
  }

  // inventory: PROV-DISP-016
  // inventory: LEGACY-0197
  /// 更新水平滚动位置
  void updateHorizontalScrollOffset(double offset) {
    state = state.copyWith(horizontalScrollOffset: offset);
  }

  /// 重新计算字体大小
  void _recalculateFontSize() {
    final settings = ref.read(settingsProvider);

    final result = FontCalculator.calculate(
      screenWidth: state.screenWidth,
      paneCharWidth: state.paneWidth,
      fontFamily: settings.fontFamily,
      minFontSize: settings.minFontSize,
    );

    state = state.copyWith(
      calculatedFontSize: result.fontSize,
      needsHorizontalScroll: result.needsScroll,
    );
  }

  /// 更新是否需要水平滚动
  void _updateScrollRequirement() {
    final settings = ref.read(settingsProvider);
    final terminalWidth = FontCalculator.calculateTerminalWidth(
      paneCharWidth: state.paneWidth,
      fontSize: state.calculatedFontSize,
      fontFamily: settings.fontFamily,
    );

    state = state.copyWith(
      needsHorizontalScroll: terminalWidth > state.screenWidth,
    );
  }

  // inventory: PROV-DISP-019
  // inventory: LEGACY-0198
  /// 设置变更时强制重新计算
  void onSettingsChanged() {
    _recalculateFontSize();
  }
}

// inventory: PROV-DISP-020
/// 终端显示 provider
final terminalDisplayProvider =
    NotifierProvider<TerminalDisplayNotifier, TerminalDisplayState>(
      () => TerminalDisplayNotifier(),
    );
