import 'dart:developer' as developer;

import 'package:flutter/painting.dart';
import 'terminal_font_styles.dart';

/// 字体大小计算结果
typedef FontCalculateResult = ({double fontSize, bool needsScroll});

/// 终端字体大小计算服务
///
/// 根据窗格字符列数与屏幕宽度计算合适的字体大小。
class FontCalculator {
  /// 默认字体大小
  static const double defaultFontSize = 14.0;

  /// 终端行高比例（行距 = fontSize × 该比例值）
  ///
  /// 与 AnsiTextView 的 itemExtent / TextStyle.height 引用同一个常量，
  /// 从结构上防止行高系数不一致（避免过去硬编码 1.4 带来的偏差）。
  static const double lineHeightRatio = 1.2;

  /// 字符宽度比例缓存（字体族名 → 比例）
  static final Map<String, double> _charWidthRatioCache = {};

  /// 默认窗格宽度（字符列数）
  static const int defaultPaneWidth = 80;

  /// 最小窗格宽度（字符列数），窄于此值的窗格会被夹到该值
  static const int minPaneWidth = 10;

  /// 根据屏幕宽度和窗格字符数计算字体大小
  ///
  /// [screenWidth] 可用屏幕宽度（像素）
  /// [paneCharWidth] 窗格宽度（字符列数）
  /// [fontFamily] 字体族名
  /// [minFontSize] 最小字体大小（下限）
  ///
  /// 返回：(fontSize, needsScroll) 记录
  static FontCalculateResult calculate({
    required double screenWidth,
    required int paneCharWidth,
    required String fontFamily,
    required double minFontSize,
  }) {
    // T031：窗格宽度小于等于 0 时回退为默认的 80
    int effectivePaneWidth = paneCharWidth;
    if (paneCharWidth <= 0) {
      developer.log(
        'Invalid pane width ($paneCharWidth), using default: $defaultPaneWidth',
        name: 'FontCalculator',
      );
      effectivePaneWidth = defaultPaneWidth;
    }
    // T032：极窄窗格（少于 10 列）夹到最小值
    else if (paneCharWidth < minPaneWidth) {
      developer.log(
        'Narrow pane ($paneCharWidth chars), clamping to minimum: $minPaneWidth',
        name: 'FontCalculator',
      );
      effectivePaneWidth = minPaneWidth;
    }

    // 屏幕宽度无效时返回默认值
    if (screenWidth <= 0) {
      developer.log(
        'Invalid screen width ($screenWidth), returning default font size',
        name: 'FontCalculator',
      );
      return (fontSize: defaultFontSize, needsScroll: false);
    }

    // 测量字符宽度比例
    final charWidthRatio = measureCharWidthRatio(fontFamily);

    // 計算: fontSize = screenWidth / (paneWidth × charWidthRatio)
    final calculatedSize = screenWidth / (effectivePaneWidth * charWidthRatio);

    final FontCalculateResult result;
    if (calculatedSize >= minFontSize) {
      result = (fontSize: calculatedSize, needsScroll: false);
    } else {
      // 计算结果低于最小字体大小时需要开启横向滚动
      result = (fontSize: minFontSize, needsScroll: true);
    }

    // T034：打印字体大小计算结果日志
    developer.log(
      'Calculated: screen=${screenWidth.toStringAsFixed(1)}px, '
      'pane=${effectivePaneWidth}chars, '
      'fontSize=${result.fontSize.toStringAsFixed(2)}pt, '
      'scroll=${result.needsScroll}',
      name: 'FontCalculator',
    );

    return result;
  }

  /// 测量字体族的字符宽度比例（带缓存）
  ///
  /// 等宽字体下，单字宽度 = fontSize × charWidthRatio。
  /// 以基准字号 100 测量并返回该比例。
  /// 为提高精度，测量 10 个字符的总宽再取平均值。
  static double measureCharWidthRatio(String fontFamily) {
    // 优先从缓存读取
    if (_charWidthRatioCache.containsKey(fontFamily)) {
      return _charWidthRatioCache[fontFamily]!;
    }

    const baseFontSize = 100.0;
    // 即使是等宽字体，数字和字母的字形度量也可能略有差异，
    // 因此混入典型字符样本一起测量取均值
    const testString = '0123456789';

    final painter = TextPainter(
      text: TextSpan(
        text: testString,
        style: TerminalFontStyles.getTextStyle(
          fontFamily,
          fontSize: baseFontSize,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    // 计算平均宽度
    // 曾有反馈说字符位置会向左偏约 0.8 个字符宽（charWidth 偏小），
    // 考虑过给计算结果加极小余量（0.01%）防止偏小；
    // 不过更根本的修正思路是同时测 'M'（宽字符）和 '0'（标准字符）来自然校准。
    // 若仍不够再做偏移补偿，先通过调整测量字符样本解决。
    final ratio = (painter.width / testString.length) / baseFontSize;

    // 写入缓存
    _charWidthRatioCache[fontFamily] = ratio;

    developer.log(
      'Cached char width ratio for "$fontFamily": $ratio',
      name: 'FontCalculator',
    );

    return ratio;
  }

  /// 清空缓存（供测试或切换字体时调用）
  static void clearCache() {
    _charWidthRatioCache.clear();
  }

  /// 计算终端显示宽度（像素）
  ///
  /// 供横向滚动容器的尺寸计算使用。
  static double calculateTerminalWidth({
    required int paneCharWidth,
    required double fontSize,
    required String fontFamily,
  }) {
    final charWidthRatio = measureCharWidthRatio(fontFamily);
    return paneCharWidth * charWidthRatio * fontSize;
  }

  /// 测量指定字体大小下精确的单字宽度
  ///
  /// 考虑到字体 hinting 与像素对齐造成的非线性缩放，
  /// 直接按实际要使用的字体大小进行测量。
  static double measureCharWidth(String fontFamily, double fontSize) {
    const testString = '0123456789';
    final painter = TextPainter(
      text: TextSpan(
        text: testString,
        style: TerminalFontStyles.getTextStyle(fontFamily, fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    return painter.width / testString.length;
  }

  /// 将终端列位置（cursorX）转换为代码单元偏移量
  ///
  /// 全角字符（CJK 汉字等）占 2 列宽度，因此 tmux 的 cursor_x（列位置）
  /// 与字符数不相等，需要通过本函数换算出正确的代码单元偏移。
  ///
  /// 同时考虑 emoji 的异体字选择符（如 VS16），按字素簇（grapheme cluster）
  /// 做准确转换。
  ///
  /// 注意：BMP 之外的字符（如 emoji）以代理对形式占 2 个代码单元，
  /// 因此返回代码单元数而非 rune 个数。
  ///
  /// [text] 目标文本
  /// [columnPosition] 终端列位置（0 起）
  ///
  /// 返回：代码单元偏移量（传给 TextPosition 的值）
  static int columnToCharOffset(String text, int columnPosition) {
    int currentColumn = 0;
    int codeUnitOffset = 0;
    final runes = text.runes.toList();

    int i = 0;
    while (i < runes.length) {
      if (currentColumn >= columnPosition) {
        break;
      }

      final rune = runes[i];
      // 预读下一个码点（用于判断是否跟有 VS16）
      final nextRune = (i + 1 < runes.length) ? runes[i + 1] : null;

      final charWidth = getCharDisplayWidthWithContext(rune, nextRune);
      currentColumn += charWidth;
      // BMP 之外（U+10000 及以上）占 2 个代码单元，其余占 1 个
      codeUnitOffset += _runeCodeUnitCount(rune);
      i++;
    }

    // 跳过紧随的零宽字符（VS16、组合附加符等）：
    // 它们与前一个字符合成绘制，TextPosition 应落在它们之后
    while (i < runes.length) {
      final rune = runes[i];
      final nextRune = (i + 1 < runes.length) ? runes[i + 1] : null;
      if (getCharDisplayWidthWithContext(rune, nextRune) > 0) {
        break;
      }
      codeUnitOffset += _runeCodeUnitCount(rune);
      i++;
    }

    return codeUnitOffset;
  }

  /// 获取一个 rune 占用的代码单元数
  ///
  /// BMP（基本多文种平面，U+0000~U+FFFF）内字符占 1 个代码单元，
  /// BMP 外字符（U+10000 及以上，如 emoji）占 2 个代码单元（代理对）。
  static int _runeCodeUnitCount(int rune) {
    return rune > 0xFFFF ? 2 : 1;
  }

  /// 获取字符的终端显示列宽（结合后续字符上下文判断）
  ///
  /// 若下一个码点是 VS16（U+FE0F），按 emoji 样式处理，返回宽度 2。
  static int getCharDisplayWidthWithContext(int codePoint, int? nextCodePoint) {
    // 零宽字符（组合符、异体字选择符等）
    if (_isZeroWidthChar(codePoint)) {
      return 0;
    }

    // 若后接 VS16（emoji 样式），多数字符会渲染为 2 列宽
    if (nextCodePoint == 0xFE0F) {
      // 本身已是 2 列宽的保持原宽
      final baseWidth = getCharDisplayWidth(codePoint);
      if (baseWidth == 2) return 2;
      // 带 VS16 会显示为 emoji 的字符宽为 2
      if (_canBeEmoji(codePoint)) return 2;
    }

    return getCharDisplayWidth(codePoint);
  }

  /// 判断是否为零宽字符
  static bool _isZeroWidthChar(int codePoint) {
    // 制御文字
    if (codePoint < 0x20) return true;
    if (codePoint >= 0x7F && codePoint < 0xA0) return true;

    // 异体字选择符（Variation Selectors）
    if (codePoint >= 0xFE00 && codePoint <= 0xFE0F) return true;
    // 异体字选择符补充平面（Variation Selectors Supplement）
    if (codePoint >= 0xE0100 && codePoint <= 0xE01EF) return true;

    // Zero Width Joiner / Non-Joiner
    if (codePoint == 0x200D || codePoint == 0x200C) return true;
    // Zero Width Space
    if (codePoint == 0x200B) return true;
    // Word Joiner
    if (codePoint == 0x2060) return true;

    // 组合字符（Combining Diacritical Marks）
    if (codePoint >= 0x0300 && codePoint <= 0x036F) return true;
    // 组合字符扩展
    if (codePoint >= 0x1AB0 && codePoint <= 0x1AFF) return true;
    if (codePoint >= 0x1DC0 && codePoint <= 0x1DFF) return true;
    if (codePoint >= 0x20D0 && codePoint <= 0x20FF) return true;
    if (codePoint >= 0xFE20 && codePoint <= 0xFE2F) return true;

    // 修饰肤色的组合符（在区域指示符之后等场景）
    if (codePoint >= 0x1F3FB && codePoint <= 0x1F3FF) return true;

    return false;
  }

  /// 判断是否为带 VS16 时可显示为 emoji 的字符
  static bool _canBeEmoji(int codePoint) {
    // Miscellaneous Symbols
    if (codePoint >= 0x2600 && codePoint <= 0x26FF) return true;
    // Dingbats
    if (codePoint >= 0x2700 && codePoint <= 0x27BF) return true;
    // Miscellaneous Symbols and Pictographs
    if (codePoint >= 0x1F300 && codePoint <= 0x1F5FF) return true;
    // Emoticons
    if (codePoint >= 0x1F600 && codePoint <= 0x1F64F) return true;
    // Transport and Map Symbols
    if (codePoint >= 0x1F680 && codePoint <= 0x1F6FF) return true;
    // Supplemental Symbols and Pictographs
    if (codePoint >= 0x1F900 && codePoint <= 0x1F9FF) return true;
    // Symbols and Pictographs Extended-A
    if (codePoint >= 0x1FA00 && codePoint <= 0x1FA6F) return true;
    // Symbols and Pictographs Extended-B
    if (codePoint >= 0x1FA70 && codePoint <= 0x1FAFF) return true;
    // 其它可呈现为 emoji 的符号
    if (codePoint >= 0x2300 && codePoint <= 0x23FF) {
      return true; // Misc Technical
    }
    if (codePoint >= 0x2B50 && codePoint <= 0x2B55) return true; // Stars etc
    // 数字键帽（keycap）字符
    if (codePoint >= 0x0023 && codePoint <= 0x0039) return true; // # 0-9
    // 其它兼具文本与 emoji 形态的二义符号
    if (codePoint == 0x00A9 || codePoint == 0x00AE) return true; // © ®
    if (codePoint == 0x2122) return true; // ™
    if (codePoint >= 0x2194 && codePoint <= 0x21AA) return true; // Arrows
    if (codePoint >= 0x231A && codePoint <= 0x231B) {
      return true; // Watch, Hourglass
    }
    if (codePoint >= 0x25AA && codePoint <= 0x25AB) return true; // Squares
    if (codePoint >= 0x25B6 && codePoint <= 0x25C0) return true; // Triangles
    if (codePoint >= 0x25FB && codePoint <= 0x25FE) return true; // Squares
    if (codePoint == 0x2614 || codePoint == 0x2615) {
      return true; // Umbrella, Hot Beverage
    }
    if (codePoint >= 0x2648 && codePoint <= 0x2653) return true; // Zodiac
    if (codePoint == 0x267F) return true; // Wheelchair
    if (codePoint == 0x2693) return true; // Anchor
    if (codePoint == 0x26A1) return true; // High Voltage
    if (codePoint >= 0x26AA && codePoint <= 0x26AB) return true; // Circles
    if (codePoint >= 0x26BD && codePoint <= 0x26BE) return true; // Sports
    if (codePoint >= 0x26C4 && codePoint <= 0x26C5) return true; // Weather
    if (codePoint == 0x26CE) return true; // Ophiuchus
    if (codePoint == 0x26D4) return true; // No Entry
    if (codePoint == 0x26EA) return true; // Church
    if (codePoint >= 0x26F2 && codePoint <= 0x26F3) {
      return true; // Fountain, Golf
    }
    if (codePoint == 0x26F5) return true; // Sailboat
    if (codePoint == 0x26FA) return true; // Tent
    if (codePoint == 0x26FD) return true; // Fuel Pump
    if (codePoint >= 0x2702 && codePoint <= 0x2709) return true; // Office items
    if (codePoint >= 0x270A && codePoint <= 0x270D) return true; // Hands
    if (codePoint == 0x270F) return true; // Pencil
    if (codePoint >= 0x2712 && codePoint <= 0x2714) return true; // Writing
    if (codePoint == 0x2716) return true; // X Mark
    if (codePoint >= 0x271D && codePoint <= 0x2721) {
      return true; // Religious symbols
    }
    if (codePoint == 0x2728) return true; // Sparkles
    if (codePoint >= 0x2733 && codePoint <= 0x2734) return true; // Asterisks
    if (codePoint == 0x2744) return true; // Snowflake
    if (codePoint == 0x2747) return true; // Sparkle
    if (codePoint >= 0x274C && codePoint <= 0x274E) return true; // X marks
    if (codePoint >= 0x2753 && codePoint <= 0x2755) {
      return true; // Question marks
    }
    if (codePoint == 0x2757) return true; // Exclamation
    if (codePoint >= 0x2763 && codePoint <= 0x2764) return true; // Hearts
    if (codePoint >= 0x2795 && codePoint <= 0x2797) return true; // Math
    if (codePoint == 0x27A1) return true; // Arrow
    if (codePoint == 0x27B0) return true; // Curly Loop
    if (codePoint == 0x27BF) return true; // Double Curly Loop
    if (codePoint >= 0x2934 && codePoint <= 0x2935) return true; // Arrows
    if (codePoint >= 0x2B05 && codePoint <= 0x2B07) return true; // Arrows
    if (codePoint >= 0x2B1B && codePoint <= 0x2B1C) return true; // Squares
    if (codePoint == 0x3030) return true; // Wavy Dash
    if (codePoint == 0x303D) return true; // Part Alternation Mark
    if (codePoint == 0x3297) return true; // Circled Ideograph Congratulation
    if (codePoint == 0x3299) return true; // Circled Ideograph Secret

    return false;
  }

  /// 获取字符的终端显示列宽（返回 0、1 或 2）
  ///
  /// 按 Unicode East Asian Width 属性判断：
  /// 全角返回 2，半角返回 1，组合字符等返回 0。
  static int getCharDisplayWidth(int codePoint) {
    // 零宽字符
    if (_isZeroWidthChar(codePoint)) {
      return 0;
    }

    // 全角字符判定（East Asian Width 的 F、W 及部分 A）：
    // CJK 统一表意文字
    if (codePoint >= 0x4E00 && codePoint <= 0x9FFF) return 2;
    // CJK 统一汉字扩展A
    if (codePoint >= 0x3400 && codePoint <= 0x4DBF) return 2;
    // CJK 统一汉字扩展B-G
    if (codePoint >= 0x20000 && codePoint <= 0x3FFFF) return 2;
    // 日文平假名
    if (codePoint >= 0x3040 && codePoint <= 0x309F) return 2;
    // 日文片假名
    if (codePoint >= 0x30A0 && codePoint <= 0x30FF) return 2;
    // 半角/全角字符块（其中的全角部分）
    if (codePoint >= 0xFF01 && codePoint <= 0xFF60) return 2;
    if (codePoint >= 0xFFE0 && codePoint <= 0xFFE6) return 2;
    // 韩文（谚文音节）
    if (codePoint >= 0xAC00 && codePoint <= 0xD7AF) return 2;
    // 韩文（谚文字母）
    if (codePoint >= 0x1100 && codePoint <= 0x11FF) return 2;
    if (codePoint >= 0x3130 && codePoint <= 0x318F) return 2;
    // CJK 符号与标点
    if (codePoint >= 0x3000 && codePoint <= 0x303F) return 2;
    // CJK互換用文字
    if (codePoint >= 0x3300 && codePoint <= 0x33FF) return 2;
    if (codePoint >= 0xFE30 && codePoint <= 0xFE4F) return 2;
    // 带圈包围字符
    if (codePoint >= 0x3200 && codePoint <= 0x32FF) return 2;
    // emoji（通常占 2 列）
    if (codePoint >= 0x1F300 && codePoint <= 0x1F9FF) return 2;
    if (codePoint >= 0x1FA00 && codePoint <= 0x1FAFF) return 2;

    // 其余按半角 1 列处理
    return 1;
  }

  /// 计算指定字体大小时屏幕宽度能容纳的最大列数
  static int calculateMaxCols({
    required double screenWidth,
    required double fontSize,
    required String fontFamily,
  }) {
    final charWidthRatio = measureCharWidthRatio(fontFamily);
    final charWidth = charWidthRatio * fontSize;
    if (charWidth <= 0) return 80;
    return (screenWidth / charWidth).floor().clamp(10, 999);
  }

  /// 计算指定字体大小时屏幕高度能容纳的最大行数
  static int calculateMaxRows({
    required double screenHeight,
    required double fontSize,
    required String fontFamily,
    double lineHeightRatio = FontCalculator.lineHeightRatio,
  }) {
    final lineHeight = fontSize * lineHeightRatio;
    if (lineHeight <= 0) return 24;
    return (screenHeight / lineHeight).floor().clamp(5, 999);
  }

  /// 计算文本的终端显示总宽度（列数）
  ///
  /// 计入异体字选择符（如 VS16）进行精确宽度计算。
  static int getTextDisplayWidth(String text) {
    int width = 0;
    final runes = text.runes.toList();

    for (int i = 0; i < runes.length; i++) {
      final rune = runes[i];
      final nextRune = (i + 1 < runes.length) ? runes[i + 1] : null;
      width += getCharDisplayWidthWithContext(rune, nextRune);
    }

    return width;
  }
}
