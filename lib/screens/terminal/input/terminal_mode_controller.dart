import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../providers/terminal_display_provider.dart'
    show terminalDisplayProvider;
import '../../../services/backend/domain/pane_frame_reader.dart'
    show PaneCaret, PaneHyperlinks;
import '../../../services/terminal/font_calculator.dart' show FontCalculator;
import '../widgets/ansi_terminal_model.dart' show TerminalMode;
import '../widgets/terminal_zoom.dart' show fitTerminalZoomFactor;
import 'terminal_input_mode.dart' show ScrollModeSource, TerminalBufferedUpdate;
import 'terminal_input_ports.dart'
    show TerminalScrollbackPort, TerminalTargetIdentityValidator;

/// 终端「显示模式」状态的唯一持有者（C7）。
///
/// 持有 `_terminalMode` / `_scrollModeSource` / `_isCopyModeDetected` / select 更新 /
/// 缓冲区的 4 个字段 / zoom 缩放 / fit-zoom 的暂存值。模式
/// 迁移的「赋值集合」用 [applyXxx] 与 HEAD 严格保持一致，重建通知
/// （`markNeedsBuild`）由调用方（[TerminalInputCoordinator]）统一触发一次。
class TerminalModeController {
  TerminalModeController({
    required this.ref,
    required this.scrollback,
    required this.validator,
  });

  final WidgetRef ref;
  final TerminalScrollbackPort scrollback;
  final TerminalTargetIdentityValidator validator;

  TerminalMode _mode = TerminalMode.normal;
  ScrollModeSource _source = ScrollModeSource.none;
  bool _isCopyModeDetected = false;

  /// 模式变化的通知。仅在 [_setMode] 检测到变化时触发
  /// （迁移到相同模式时不触发）。是否「已离开 select」
  /// 这类判断不在这里做，交给调用方（root）。可为 null
  /// （未设置则不触发）。不 throw。同步。
  void Function(TerminalMode previous, TerminalMode next)? onModeChanged;

  /// [_mode] 的唯一写入口（把直接写 `_mode` 的地方都收拢到这里）。
  /// 只有发生变化（[previous] != [next]）时才触发 [onModeChanged]。
  void _setMode(TerminalMode next) {
    final previous = _mode;
    _mode = next;
    if (previous != next) {
      onModeChanged?.call(previous, next);
    }
  }

  // 用于保持选择状态（滚动模式下抑制更新，C7）。
  String _bufferedContent = '';
  bool _hasBufferedUpdate = false;
  PaneCaret? _bufferedCaret;
  PaneHyperlinks? _bufferedHyperlinks;
  Object? _bufferedTargetIdentity;

  // 缩放倍率 / scrollSend 自动适配缩放的暂存值。
  double _zoomScale = 1.0;
  double? _zoomBeforeScrollSend;

  // --- getters（root build / ui / session 读取） ---

  TerminalMode get mode => _mode;
  ScrollModeSource get source => _source;
  bool get isCopyModeDetected => _isCopyModeDetected;
  bool get hasBufferedUpdate => _hasBufferedUpdate;
  String get bufferedContent => _bufferedContent;
  PaneHyperlinks? get bufferedHyperlinks => _bufferedHyperlinks;
  double get zoomScale => _zoomScale;

  /// 当前生效的缩放倍率（持久化的 zoomFactor × 双指缩放中的预览 _zoomScale）。
  double get effectiveZoom =>
      ref.read(settingsProvider).zoomFactor * _zoomScale;

  /// 生效缩放是否不等于 1 倍（用于指示器/重置的可用性判定）。
  bool get isZoomed => (effectiveZoom - 1.0).abs() > 0.005;

  // --- zoom ---

  /// AnsiTextView.onZoomChanged（与 HEAD 的 `_zoomScale = scale` 相同）。
  void onZoomChanged(double scale) {
    _zoomScale = scale;
  }

  // --- 模式迁移（赋值集合与 HEAD 的各 setState 严格一致，R1/R2） ---

  /// 回到普通模式（`_resetTerminalMode` / copy-mode 结束时的正确集合）。
  void applyNormal() {
    _setMode(TerminalMode.normal);
    _source = ScrollModeSource.none;
    _isCopyModeDetected = false;
    _clearBuffer();
  }

  /// 进入 scrollSend 模式（原子性契约 C1：同时设置 mode 与 source）。
  void applyScrollSend() {
    _setMode(TerminalMode.scrollSend);
    _source = ScrollModeSource.none;
    _isCopyModeDetected = false;
    _clearBuffer();
  }

  /// 进入 select 模式（手动、copy-mode cancel 入口）。
  void applySelectManual() {
    _setMode(TerminalMode.select);
    _source = ScrollModeSource.manual;
    _isCopyModeDetected = false;
    _clearBuffer();
  }

  /// 进入 select 模式（专用于滚动到顶后加载更早历史，对应 HEAD 的
  /// `_loadDeepHistoryOnScroll` 的 setState。copy-mode 标志和缓冲区
  /// 都不动）。
  void applySelectForHistory() {
    _setMode(TerminalMode.select);
    _source = ScrollModeSource.manual;
  }

  /// tmux copy-mode 自动检测（由 poll 调用，与 HEAD 的 setState 相同）。
  void applySelectTmux({required bool fromScrollSend}) {
    if (fromScrollSend) _isCopyModeDetected = true;
    _setMode(TerminalMode.select);
    _source = ScrollModeSource.tmux;
  }

  /// tmux copy-mode 结束（由 poll 调用，与 HEAD 的 setState 相同。缓冲区
  /// 不清空，应用由调用方的 `onApplyBuffered` 完成）。
  void applyTmuxEnded() {
    _setMode(TerminalMode.normal);
    _source = ScrollModeSource.none;
    _isCopyModeDetected = false;
  }

  /// 显式清空缓冲区（模式迁移时已应用、属于多余时才需要）。
  void clearBuffer() => _clearBuffer();

  // --- C7 选择缓冲区（三段契约） ---

  /// 1. session poll 写入缓冲区。
  void captureSelectUpdate({
    required String content,
    PaneCaret? caret,
    PaneHyperlinks? hyperlinks,
    Object? targetIdentity,
  }) {
    _bufferedContent = content;
    _bufferedCaret = caret;
    _bufferedHyperlinks = hyperlinks;
    _hasBufferedUpdate = true;
    _bufferedTargetIdentity = targetIdentity;
  }

  /// 2. 由 session 的 apply 侧调用，**丢弃判定（identity 比对）由 herdr API
  /// （validator）负责**。不一致则丢弃并返回 null。
  TerminalBufferedUpdate? takeBufferedUpdate() {
    if (!_hasBufferedUpdate) return null;
    if (!validator.isCurrent(_bufferedTargetIdentity)) {
      _clearBuffer();
      return null;
    }
    final update = TerminalBufferedUpdate(
      content: _bufferedContent,
      caret: _bufferedCaret,
      hyperlinks: _bufferedHyperlinks,
      targetIdentity: _bufferedTargetIdentity,
    );
    _clearBuffer();
    return update;
  }

  // --- scrollSend 自动适配缩放（TERM-ZOOM-FIT-007/006） ---

  /// 进入 scrollSend 模式时，仅当配置 [autoFitZoomOnScrollSend] 为 ON 且当前
  /// 缩放下终端超出屏幕时，才做缩小适配。
  void applyScrollSendFitZoom() {
    final settings = ref.read(settingsProvider);
    if (!settings.autoFitZoomOnScrollSend) return;
    // 已应用过临时缩放则不再重复应用（防模式迁移嵌套）。
    if (_zoomBeforeScrollSend != null) return;

    final display = ref.read(terminalDisplayProvider);
    final paneWidth = scrollback.displayedPaneWidth;
    final paneHeight = scrollback.displayedPaneHeight;
    if (display.screenWidth <= 0 || display.screenHeight <= 0) return;
    if (paneWidth <= 0 || paneHeight <= 0) return;

    // 推导出与 AnsiTextView 相同的 baseFontSize（调整模式分支，遵循 D12）。
    final double baseFontSize;
    if (settings.isAutoFit) {
      final calc = FontCalculator.calculate(
        screenWidth: display.screenWidth,
        paneCharWidth: paneWidth,
        fontFamily: settings.fontFamily,
        minFontSize: settings.minFontSize,
      );
      baseFontSize = calc.fontSize;
    } else {
      baseFontSize = settings.fontSize;
    }

    final fit = fitTerminalZoomFactor(
      screenWidth: display.screenWidth,
      screenHeight: display.screenHeight,
      paneCharWidth: paneWidth,
      paneHeight: paneHeight,
      baseFontSize: baseFontSize,
      charWidthRatio: FontCalculator.measureCharWidthRatio(settings.fontFamily),
      lineHeightRatio: FontCalculator.lineHeightRatio,
    );

    final current = settings.zoomFactor;
    // 不大于当前值（适配只做缩小，不放大）。
    final target = math.min(current, fit);
    if ((target - current).abs() < 0.005) return; // 无变化

    _zoomBeforeScrollSend = current;
    ref.read(settingsProvider.notifier).setZoomFactor(target);
  }

  /// 把 scrollSend 自动适配缩放恢复到应用前的值。
  void restoreScrollSendZoom() {
    final saved = _zoomBeforeScrollSend;
    if (saved == null) return;
    _zoomBeforeScrollSend = null;
    ref.read(settingsProvider.notifier).setZoomFactor(saved);
  }

  void _clearBuffer() {
    _bufferedContent = '';
    _hasBufferedUpdate = false;
    _bufferedCaret = null;
    _bufferedHyperlinks = null;
    _bufferedTargetIdentity = null;
  }
}
