import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_muxpod/theme/terminal_colors.dart';

import 'ansi_models.dart';
import 'terminal_font_styles.dart';

/// 行 → TextSpan 渲染缓存条目（供 [AnsiSpanRenderer] 内部使用）。
class _LineSpan {
  final TextSpan span;
  final double fontSize;
  final String fontFamily;
  const _LineSpan(this.span, this.fontSize, this.fontFamily);
}

/// 链接 recognizer 解析器：URL → 点击手势识别器。
///
/// 返回 null 的 URL 不附带 recognizer（只保留下划线样式但不可点击——不可识别
/// URL 的设计如此）。recognizer 的所有权与释放归传入解析器的调用方
///（行组件的 State）负责；renderer 与 span 缓存绝不持有 recognizer
///（带 resolver 构建时绕过缓存）。
typedef LinkTapResolver = TapGestureRecognizer? Function(String url);

/// 从 ParsedLine / 片段序列构建 TextSpan。
///
/// 持有「行 → TextSpan」的弱引用缓存（[_spanCache]）。缓存键依赖
/// [ParsedLine] 实例身份，因此必须原样传入由 [AnsiLineParser] 生成并复用的
/// 实例（门面在委托调用时会用 assert 校验这一点）。
class AnsiSpanRenderer {
  /// 默认前景色
  final Color defaultForeground;

  /// 默认背景色
  final Color defaultBackground;

  AnsiSpanRenderer({
    this.defaultForeground = const Color(0xFFD4D4D4),
    this.defaultBackground = const Color(0xFF1E1E1E),
  });

  /// 行 → TextSpan 的渲染缓存（弱引用键为 ParsedLine）。
  /// ParsedLine 被 GC 回收后对应条目也随之消失，不会泄漏。
  /// 避免滚动或重建时每帧都为可见行重新创建 TextSpan。
  final Expando<_LineSpan> _spanCache = Expando<_LineSpan>('lineSpan');

  /// 将片段转换为 TextSpan
  TextSpan toTextSpan(
    List<AnsiSegment> segments, {
    required double fontSize,
    required String fontFamily,
    LinkTapResolver? linkTapResolver,
  }) {
    return TextSpan(
      children: segments
          .map(
            (segment) => _segmentToTextSpan(
              segment,
              fontSize: fontSize,
              fontFamily: fontFamily,
              linkTapResolver: linkTapResolver,
            ),
          )
          .toList(),
    );
  }

  /// 将单个片段转换为应用了渲染样式的 TextSpan
  ///
  /// 背景色始终以不透明方式设置（HYP-4 不透明化）。这是为了防止出现
  ///「中间含默认样式区间、且行尾颜色填满整行导致没有末尾重置」的行
  ///（endStyle=某颜色 → 全宽背景层带色）时，中间默认 span 保持透明透出
  /// 下层颜色的情况。默认背景 span 会填充不透明的 defaultBackground
  ///（与父容器背景一致），因此正常视觉效果不变。反色与实际背景色也照常填充。
  /// [resolvePaintColors] 中的 paintBackground 判断则保留给行背景层
  ///（[effectiveLineBackgroundColor]）使用。
  TextSpan _segmentToTextSpan(
    AnsiSegment segment, {
    required double fontSize,
    required String fontFamily,
    LinkTapResolver? linkTapResolver,
  }) {
    final style = segment.style;
    final url = segment.url;
    final (:foreground, :background, :paintBackground) = resolvePaintColors(
      style,
    );
    var fg = foreground;
    final bg = background;

    // 链接颜色：仅在 SGR 未显式设置前景色时应用（不覆盖 SGR 颜色）。
    // 应用时机固定在 resolvePaintColors 之后、dim 之前（测试期望值已固定）。
    if (url != null && style.foreground == null) {
      fg = TerminalColors.brightBlue;
    }

    // 暗色（dim）
    if (style.dim) {
      fg = fg.withValues(alpha: 0.5);
    }

    // 反色时空格可能不绘制背景，因此替换为不换行空格（No-Break Space）
    String text = segment.text;
    if (style.inverse) {
      text = text.replaceAll(' ', '\u00A0');
    }

    return TextSpan(
      text: text,
      style: TerminalFontStyles.getTextStyle(
        fontFamily,
        fontSize: fontSize,
        color: fg,
        backgroundColor: bg,
        fontWeight: style.bold ? FontWeight.bold : FontWeight.normal,
        fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
        decoration: TextDecoration.combine([
          if (style.underline) TextDecoration.underline,
          if (style.strikethrough) TextDecoration.lineThrough,
          // 链接下划线「叠加」到 SGR 装饰上，而不是直接覆盖。
          if (url != null) TextDecoration.underline,
        ]),
      ),
      // recognizer 只在存在 resolver 时附带（resolver == null 的
      // 已缓存 span 不会混入 recognizer）。
      recognizer: url != null && linkTapResolver != null
          ? linkTapResolver(url)
          : null,
    );
  }

  /// 根据片段/行样式决定渲染前景色、背景色以及「是否绘制背景」。
  ///
  /// inverse（反色）时交换前后景颜色。`paintBackground`（`inverse || 背景 != default`）
  /// 是行背景层（[effectiveLineBackgroundColor]）是否需要绘制的统一判定来源（R3）；
  /// 而 [_segmentToTextSpan] 侧因做了不透明处理始终设置背景色（HYP-4）。
  ({Color foreground, Color background, bool paintBackground})
  resolvePaintColors(AnsiStyle style) {
    var fg = style.foreground ?? defaultForeground;
    var bg = style.background ?? defaultBackground;
    if (style.inverse) {
      final temp = fg;
      fg = bg;
      bg = temp;
    }
    return (
      foreground: fg,
      background: bg,
      paintBackground: style.inverse || bg != defaultBackground,
    );
  }

  /// 返回整行有效背景色（延伸至行末，用于空行背景层）。
  ///
  /// tmux capture-pane 不会输出「行末默认背景的空单元格」，并在行以有色样式结束时
  /// 补一个合成的 `\x1b[49m`（skeptic 线上实验，EV-LOG-006）。因此行尾单元格
  /// 的真实样式是「行内最后一次 SGR 生效后的样式」即 [ParsedLine.endStyle]，
  /// 非空行也应从 endStyle 推导（旧的「与最后一个片段相同」假设是错误的）。
  ///
  /// 例外：最后一个片段**以带背景的空白结尾**的行（例如应用显式绘制的有色空格列，
  /// EV-LOG-006 型），这些空白是真实的有色单元格；而真机 Flutter 不会绘制 span
  /// 末尾空白的背景（EV-LOG-003 中原本蓝色只画到 x=8..158），此时保留最后片段颜色的
  /// 全宽背景层（避免 PR#98「颜色填至行末」修复回退）。末尾不是空白的行（S1/S3/S4）
  /// 余白处使用 endStyle。
  ///
  /// 若结果等于默认背景色则返回 null（无需额外背景层）。
  Color? effectiveLineBackgroundColor(ParsedLine line) {
    if (line.segments.isNotEmpty) {
      final last = line.segments.last;
      final lastResolved = resolvePaintColors(last.style);
      // 最后片段带背景且以空白结尾 → 优先按真实有色空格列处理（EV-LOG-006 型）
      if (lastResolved.paintBackground && _endsWithWhitespace(last.text)) {
        return lastResolved.background;
      }
    }
    final endResolved = resolvePaintColors(line.endStyle);
    return endResolved.paintBackground ? endResolved.background : null;
  }

  /// 判断文本是否以空白字符结尾（含全角空格和 Tab）。
  static bool _endsWithWhitespace(String text) {
    if (text.isEmpty) return false;
    final lastRun = text.codeUnits.last;
    return lastRun == 0x20 ||
        lastRun == 0x09 ||
        lastRun == 0x00A0 ||
        lastRun == 0x3000;
  }

  /// 将 ParsedLine 转换为 TextSpan
  ///
  /// [linkTapResolver] 为 null 时走缓存路径（遵循原有约定：同一 ParsedLine 对应同一
  /// TextSpan）。非 null 时每次构建带 recognizer 的 span，且**既不读也不写**
  /// span 缓存（避免把带 recognizer 的 span 留在缓存中被复用，设计 D5）。装饰效果
  ///（下划线、颜色）由 [ParsedLine] 确定性地导出，因此有无 resolver 外观完全一致。
  TextSpan lineToTextSpan(
    ParsedLine line, {
    required double fontSize,
    required String fontFamily,
    LinkTapResolver? linkTapResolver,
  }) {
    if (linkTapResolver != null) {
      return toTextSpan(
        line.segments,
        fontSize: fontSize,
        fontFamily: fontFamily,
        linkTapResolver: linkTapResolver,
      );
    }
    final cached = _spanCache[line];
    if (cached != null &&
        cached.fontSize == fontSize &&
        cached.fontFamily == fontFamily) {
      return cached.span;
    }
    final span = toTextSpan(
      line.segments,
      fontSize: fontSize,
      fontFamily: fontFamily,
    );
    _spanCache[line] = _LineSpan(span, fontSize, fontFamily);
    return span;
  }

  /// 构建在指定字符位置直接嵌入光标（任意内联组件）的行 span。
  ///
  /// 用于把光标直接嵌入文本布局的精确位置，而不是用 Stack + Positioned
  /// 盖在上面（针对 Issue #70 根因的修复方案）。
  ///
  /// - [caretCharOffset]：插入光标的代码单元偏移，可以在片段边界、行末或空行
  ///   （会自动夹在有效范围内）。
  /// - [padColumns]：当光标需要放在行文本末尾右侧若干列时的填充单元格数
  ///   （用不换行空格补齐）。
  /// - [caret]：要插入的内联组件；为 null 时返回透传了 [linkTapResolver] 的普通行 span
  ///  （支持光标闪烁关闭相下仍能点击链接，H2）。
  /// - [linkTapResolver]：向链接片段注入 recognizer 的解析器。
  ///   即使光标按 substring 切开链接片段，两半也都会保留原 url。
  ///   含光标的行本就不进 span 缓存，因此无需额外考虑绕过缓存。
  TextSpan lineToTextSpanWithCaret(
    ParsedLine line, {
    required double fontSize,
    required String fontFamily,
    required int caretCharOffset,
    required int padColumns,
    InlineSpan? caret,
    LinkTapResolver? linkTapResolver,
  }) {
    if (caret == null) {
      // 光标熄灭相（H2）：普通行 span 路径也透传 resolver，
      // 保证光标闪烁的两个相位都能正常点击链接。
      return lineToTextSpan(
        line,
        fontSize: fontSize,
        fontFamily: fontFamily,
        linkTapResolver: linkTapResolver,
      );
    }

    final spans = <InlineSpan>[];
    var consumed = 0;
    var inserted = false;

    for (final segment in line.segments) {
      final segLen = segment.text.length;
      if (!inserted && caretCharOffset <= consumed + segLen) {
        final local = (caretCharOffset - consumed).clamp(0, segLen);
        if (local > 0) {
          spans.add(
            _segmentToTextSpan(
              AnsiSegment(
                segment.text.substring(0, local),
                segment.style,
                // 光标切分也不丢失 url（延续原链接片段属性）。
                url: segment.url,
              ),
              fontSize: fontSize,
              fontFamily: fontFamily,
              linkTapResolver: linkTapResolver,
            ),
          );
        }
        spans.add(caret);
        if (local < segLen) {
          spans.add(
            _segmentToTextSpan(
              AnsiSegment(
                segment.text.substring(local),
                segment.style,
                url: segment.url,
              ),
              fontSize: fontSize,
              fontFamily: fontFamily,
              linkTapResolver: linkTapResolver,
            ),
          );
        }
        inserted = true;
      } else {
        spans.add(
          _segmentToTextSpan(
            segment,
            fontSize: fontSize,
            fontFamily: fontFamily,
            linkTapResolver: linkTapResolver,
          ),
        );
      }
      consumed += segLen;
    }

    if (!inserted) {
      // 光标位于行文本末尾右侧时：先用填充单元格把位置补齐再插入
      if (padColumns > 0) {
        spans.add(TextSpan(text: '\u00A0' * padColumns));
      }
      spans.add(caret);
    }

    return TextSpan(children: spans);
  }
}
