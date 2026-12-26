import 'package:flutter/material.dart';

import '../../../../services/backend/domain/pane_frame_reader.dart';
import '../../../../services/terminal/ansi_parser.dart';
import '../../../../services/terminal/font_calculator.dart';
import '../../../../theme/design_colors.dart';

/// ANSI 显示模型（重建优化的核心）。
///
/// [AnsiParser]、解析结果缓存、行高、光标位置解析、光标 span 等
/// 负责解析结果生成。State 在 build 中每次调用 [parsedLines] 并
/// 缓存键（text / fontSize / fontFamily）一致期间不重新解析。
///
/// 前景色与背景色由父组件通过构造函数传入，
/// 配色变化时通过 [updatePalette] 重建 AnsiParser 并使缓存失效
/// （与旧 `didUpdateWidget` 里重建 parser 并 `_invalidateCache` 完全等价）。
class AnsiDisplayModel {
  AnsiParser _parser;

  /// 已解析行数据缓存（用于虚拟滚动）
  List<ParsedLine>? _cachedParsedLines;
  String? _cachedText;
  double? _cachedFontSize;
  String? _cachedFontFamily;

  /// 每行高度（虚拟滚动采用固定行高）
  double _lineHeight = 20.0;

  AnsiDisplayModel({required Color foreground, required Color background})
    : _parser = AnsiParser(
        defaultForeground: foreground,
        defaultBackground: background,
      );

  /// 当前使用的解析器实例（用于生成行 span 与解析背景色）。
  AnsiParser get parser => _parser;

  /// 最近一次解析出的行数据（供滚动指令计算光标行位置用）。
  ///
  /// 未解析前（build 之前）为 null，scrollToCaret 做空值守卫直接忽略。
  List<ParsedLine>? get parsedLinesCache => _cachedParsedLines;

  /// 当前行高（最近一次解析时的 `fontSize × lineHeightRatio`）。
  double get lineHeight => _lineHeight;

  /// 字体颜色变化时重建解析器并使缓存失效。
  ///
  /// 旧 `didUpdateWidget` 中「仅在颜色不一致时才
  /// 重新创建 `AnsiParser(defaultForeground:…, defaultBackground:…)` 并
  /// 等价于 `_invalidateCache()`」（v2，critique §2.2）。
  void updatePalette({required Color foreground, required Color background}) {
    _parser = AnsiParser(
      defaultForeground: foreground,
      defaultBackground: background,
    );
    _cachedParsedLines = null;
    _cachedText = null;
    _cachedFontSize = null;
    _cachedFontFamily = null;
  }

  /// 获取行数据（使用缓存，供虚拟滚动按需读取）。
  ///
  /// 缓存有效期间不重新解析（parseLines 只重新解析有变化的行，
  /// 内部使用增量解析方式）。
  List<ParsedLine> parsedLines({
    required String text,
    required double fontSize,
    required String fontFamily,
  }) {
    final textChanged = _cachedText != text;

    if (_cachedParsedLines != null &&
        !textChanged &&
        _cachedFontSize == fontSize &&
        _cachedFontFamily == fontFamily) {
      return _cachedParsedLines!;
    }

    _cachedParsedLines = _parser.parseLines(text);
    _cachedText = text;
    _cachedFontSize = fontSize;
    _cachedFontFamily = fontFamily;

    _lineHeight = fontSize * FontCalculator.lineHeightRatio;

    return _cachedParsedLines!;
  }

  /// 计算绘制用的最终光标位置与是否绘制标志（纯静态函数）。
  ///
  /// - [PaneCaret]（herdr·Phase 4）非 null 时：`visible && 位置已知（x/y
  ///   non-null）&& 在 frame 范围内` 时才绘制（[draw] == true）。
  ///   隐藏、位置未知或越界时不绘制（不作用于旧的 cursorX/cursorY）
  ///   不回退。将 `cursor:null` 观测与合法的 `(0,0)` 区分开）。
  /// - [PaneCaret] 为 null（tmux 等或未获取到）时：与原来一样用 [cursorX] /
  ///   并绘制 [cursorY]。
  static ({int x, int y, bool draw}) resolveCaret({
    required PaneCaret? caret,
    required int cursorX,
    required int cursorY,
  }) {
    if (caret == null) {
      return (x: cursorX, y: cursorY, draw: true);
    }
    final x = caret.x;
    final y = caret.y;
    final draw =
        caret.visible &&
        x != null &&
        y != null &&
        x >= 0 &&
        y >= 0 &&
        // 帧尺寸未知（<= 0）时跳过范围校验。
        (caret.frameWidth <= 0 || x < caret.frameWidth) &&
        (caret.frameHeight <= 0 || y < caret.frameHeight);
    return (x: x ?? cursorX, y: y ?? cursorY, draw: draw);
  }

  /// 构建光标（细竖线）的内联元素（纯静态方法）。
  ///
  /// 作为零宽占位（[WidgetSpan]）嵌入文本内精确字符边界
  /// 插入到文本流中，用 [OverflowBox] 叠加在下一个字符位置绘制，完全不占文本宽度，
  /// 不会改变总宽度，后续字符的绘制位置仍严格对齐终端字符格。
  static WidgetSpan caretSpan(double fontSize) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: SizedBox(
        width: 0,
        height: 0,
        child: OverflowBox(
          maxWidth: 2,
          maxHeight: fontSize,
          alignment: Alignment.center,
          child: SizedBox(
            width: 2,
            height: fontSize,
            child: const ColoredBox(color: DesignColors.primary),
          ),
        ),
      ),
    );
  }
}
