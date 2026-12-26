import 'dart:ui' show BoxHeightStyle, BoxWidthStyle;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;

import '../../../../services/terminal/ansi_parser.dart';
import '../../../../services/terminal/font_calculator.dart';
import '../../../../theme/design_colors.dart';
import '../../../../utils/external_links.dart';
import 'ansi_display_model.dart';
import 'ansi_link_probe.dart';
import 'ansi_terminal_model.dart';
import 'ansi_text_selection.dart';

/// 终端的单行渲染（P3-2）。
///
/// 只有光标行用 [ValueListenableBuilder] 重建，并把光标
/// 作为 RichText 内的内联 WidgetSpan 插入（不用合成、不用 Positioned）。
/// 行背景层（C-001）用 IgnorePointer 包起来，不抢点击和选择。
///
/// OSC 8 链接（Issue #61、Phase 5 #14）：链接行构建带 recognizer 的
/// TextSpan。recognizer 的生命周期约定：
///
/// - **创建者** = [_AnsiLineRowState]（仅非选择模式且为链接行时。
///   创建时用 `tryParseExternalHttpUri` 过滤 scheme，非 https/http
///   视为「只带装饰、不可点击」（D8 规范）。
/// - **销毁者** = 同一个 State（`dispose` + `didUpdateWidget` 在行/模式变化时
///   全部 dispose）。
/// - **与缓存的交互** = 无（带 resolver 的 span 既不读也不写
///   span 缓存，即渲染器约定）。闪烁期间用 `identical(line)` 判断
///   复用 recognizer，因此不会累积。
/// - **同一 URL 的 recognizer 共享约定（M4）**：行内出现多个相同 URL 时
///   也以 URL 为键共享同一个实例。
class AnsiLineRow extends StatefulWidget {
  const AnsiLineRow({
    super.key,
    required this.line,
    required this.index,
    required this.content,
    required this.parsedLineCount,
    required this.paneHeight,
    required this.mode,
    required this.showTerminalCursor,
    required this.resolvedCaret,
    required this.caretVisible,
    required this.baseTextStyle,
    required this.fontSize,
    required this.fontFamily,
    required this.terminalWidth,
    required this.lineHeight,
    required this.needsHorizontalScroll,
    this.onLinkTap,
    this.probeRegistry,
    this.textProbeRegistry,
    this.selectionRange,
  });

  /// 要渲染的行。
  final ParsedLine line;

  /// 本行的索引（用于判断是否为光标行）。
  final int index;

  /// 显示模型（parser、光标 span 生成）。
  final AnsiDisplayModel content;

  /// 已解析的行数（用于计算光标行）。
  final int parsedLineCount;

  /// pane 的字符高度。
  final int paneHeight;

  /// 操作模式。
  final TerminalMode mode;

  /// 是否显示光标（设置）。
  final bool showTerminalCursor;

  /// 解析出的光标位置（含 draw 开关）。
  final ({int x, int y, bool draw}) resolvedCaret;

  /// 光标闪烁监听器。
  final ValueListenable<bool> caretVisible;

  /// 与具体行无关的基础样式。
  final TextStyle baseTextStyle;

  /// 实际字体大小。
  final double fontSize;

  /// 字体族。
  final String fontFamily;

  /// 终端宽度（背景层、水平滚动用）。
  final double terminalWidth;

  /// 行高。
  final double lineHeight;

  /// 是否需要水平滚动（判断是否套用固定宽度容器）。
  final bool needsHorizontalScroll;

  /// OSC 8 链接点击回调的接入口（Issue #61）。
  ///
  /// 向启动协调器（terminal_view_shell）传递的去向。默认 null，
  /// 未连接时 recognizer 仍会创建，但点击不会有任何反应。
  final void Function(String url)? onLinkTap;

  /// 选择模式下的链接点击解析注册表（Phase 5 #15）。
  ///
  /// 非 null 时注册本行的 State，响应选择模式的点击探测
  /// （[AnsiSelectModeTapProbe]）的 global 位置解析。
  /// null 表示不注册（原有行为）。
  final AnsiLinkProbeRegistry? probeRegistry;

  /// 文本选择命中测试注册表（长按选字用）。
  ///
  /// 非 null 时注册本行的 State，响应 global 位置 →（行, 字符偏移）
  /// 的解析。null 表示不注册。
  final AnsiTextProbeRegistry? textProbeRegistry;

  /// 本行被选中的字符区间（null = 本行无选区）。
  final TerminalLineRange? selectionRange;

  @override
  State<AnsiLineRow> createState() => _AnsiLineRowState();
}

class _AnsiLineRowState extends State<AnsiLineRow>
    implements AnsiLinkProbeTarget, AnsiTextProbeTarget {
  /// URL → 点击识别器（创建者和销毁者都是本 State）。
  final Map<String, TapGestureRecognizer> _recognizers =
      <String, TapGestureRecognizer>{};

  /// 创建 recognizer 时的行（用 identical 判断来复用）。
  ParsedLine? _builtForLine;

  @override
  void initState() {
    super.initState();
    widget.probeRegistry?.register(this);
    widget.textProbeRegistry?.register(this);
  }

  @override
  void didUpdateWidget(AnsiLineRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 行或模式变化时重建 recognizer（旧实例确保
    // dispose。下一次 build 时由 _ensureRecognizers 重新创建）。
    if (!identical(oldWidget.line, widget.line) ||
        oldWidget.mode != widget.mode) {
      _disposeRecognizers();
      _builtForLine = null;
    }
    // 更换探测注册的目标。
    if (!identical(oldWidget.probeRegistry, widget.probeRegistry)) {
      oldWidget.probeRegistry?.unregister(this);
      widget.probeRegistry?.register(this);
    }
    // 行索引变化（列表元素被复用）或注册表变化时重新登记。
    if (!identical(oldWidget.textProbeRegistry, widget.textProbeRegistry) ||
        oldWidget.index != widget.index) {
      oldWidget.textProbeRegistry?.unregister(this);
      widget.textProbeRegistry?.register(this);
    }
  }

  @override
  void dispose() {
    widget.probeRegistry?.unregister(this);
    widget.textProbeRegistry?.unregister(this);
    _disposeRecognizers();
    super.dispose();
  }

  /// 销毁持有的全部 recognizer（销毁者 = 本 State）。
  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  /// 为行内去重后的 URL 准备 recognizer。
  ///
  /// 在 `identical(_builtForLine, widget.line)` 成立期间不重新创建，
  /// 所以即使 500ms 闪烁导致 span 重建，recognizer 仍被复用
  /// （不会累积，回应 critic R1）。
  void _ensureRecognizers() {
    if (identical(_builtForLine, widget.line)) {
      return;
    }
    _disposeRecognizers();
    for (final url
        in widget.line.segments
            .map((segment) => segment.url)
            .whereType<String>()
            .toSet()) {
      // scheme 过滤：非 https/http 只带装饰、不可点击（D8 规范）。
      // 点击时的守卫在启动协调器侧形成第二道防线。
      final uri = tryParseExternalHttpUri(url);
      if (uri == null) {
        continue;
      }
      _recognizers[url] = TapGestureRecognizer()
        ..onTap = () => widget.onLinkTap?.call(url);
    }
    _builtForLine = widget.line;
  }

  /// 传给渲染器的 resolver（URL → 已创建的 recognizer。未识别的 URL
  /// 只有装饰、没有 recognizer）。
  LinkTapResolver get _linkTapResolver =>
      (url) => _recognizers[url];

  /// 当前模式是否允许创建链接 recognizer。
  ///
  /// 选择模式下 SelectionArea 会吃掉点击，因此不创建 recognizer，
  /// 点击走探测路径（#15）触发。normal / scrollSend 则
  /// 直接接 recognizer（scrollSend 沿用不布置 onTap 的既有设计，
  /// 与纵向拖拽发送在 arena 中并存）。
  bool get _linkTappable => widget.mode != TerminalMode.select;

  bool get _hasLinks =>
      widget.line.segments.any((segment) => segment.url != null);

  // === AnsiLinkProbeTarget 实现（选择模式点击探测、#15） ===

  @override
  bool get isProbeValid => mounted;

  @override
  String? resolveLinkAt(Offset globalPosition) {
    if (!mounted) {
      return null;
    }
    final paragraph = _findRenderParagraph();
    if (paragraph == null) {
      return null;
    }
    final local = paragraph.globalToLocal(globalPosition);
    if (!paragraph.size.contains(local)) {
      return null;
    }
    final position = paragraph.getPositionForOffset(local);
    return _urlAtTextOffset(position.offset);
  }

  /// 查找本行的 RichText（RenderParagraph）。
  ///
  /// 行可能被 Stack / SizedBox 等包裹，所以向下遍历渲染树，
  /// 返回第一个 RenderParagraph（一行里只有一个文本 RichText）。
  RenderParagraph? _findRenderParagraph() {
    final renderObject = context.findRenderObject();
    if (renderObject == null) {
      return null;
    }
    if (renderObject is RenderParagraph) {
      return renderObject;
    }
    RenderParagraph? found;
    void visit(RenderObject child) {
      if (found != null) {
        return;
      }
      if (child is RenderParagraph) {
        found = child;
        return;
      }
      child.visitChildren(visit);
    }

    visit(renderObject);
    return found;
  }

  /// 根据各段累计字符数，返回包含 [offset] 的那一段的 URL。
  ///
  /// span 文本与各段文本拼接后的字符位置 1:1 对应
  /// （inverse 时替换成 NBSP 不改变字符数）。选择模式下不会对光标行
  /// 插入 WidgetSpan（光标分支只在 normal 模式生效），
  /// 因此这个对应关系成立。行尾（填充区域等）返回 null。
  String? _urlAtTextOffset(int offset) {
    var start = 0;
    for (final segment in widget.line.segments) {
      final end = start + segment.text.length;
      if (offset >= start && offset < end) {
        return segment.url;
      }
      start = end;
    }
    return null;
  }

  // === AnsiTextProbeTarget 实现（长按选字的命中测试） ===

  /// 本行纯文本的字符数（不含光标占位与行尾补齐列）。
  int get _plainLength =>
      widget.line.segments.fold<int>(0, (sum, s) => sum + s.text.length);

  @override
  int get lineIndex => widget.index;

  @override
  double verticalDistanceTo(Offset globalPosition) {
    final paragraph = _findRenderParagraph();
    if (paragraph == null || !paragraph.attached) return double.infinity;
    final local = paragraph.globalToLocal(globalPosition);
    final height = paragraph.size.height;
    // 行区间取 [0, height)：正好落在行底边上的点归下一行，否则行与行的交界
    // 会被上一行"吞掉"。
    if (local.dy < 0) return -local.dy;
    if (local.dy >= height) return local.dy - height + 1e-6;
    return 0;
  }

  @override
  Offset? globalPositionForOffset(int offset) {
    final paragraph = _findRenderParagraph();
    if (paragraph == null || !paragraph.attached) return null;
    final x = paragraph
        .getOffsetForCaret(TextPosition(offset: offset), Rect.zero)
        .dx;
    return paragraph.localToGlobal(Offset(x, 0));
  }

  @override
  int resolveOffset(Offset globalPosition) {
    final paragraph = _findRenderParagraph();
    if (paragraph == null) return 0;
    final local = paragraph.globalToLocal(globalPosition);
    final length = _plainLength;
    if (local.dx <= 0) return 0;
    if (local.dx >= paragraph.size.width) return length;
    final position = paragraph.getPositionForOffset(
      Offset(local.dx, local.dy.clamp(0.0, paragraph.size.height)),
    );
    return position.offset.clamp(0, length);
  }

  @override
  Widget build(BuildContext context) {
    // 光标的绘制处理
    // 计算光标位置所在的行索引
    // parsedLines 包含历史 + 可见区域。
    // 末尾的 paneHeight 行是可见区域。
    final int cursorLineIndex;
    if (widget.parsedLineCount >= widget.paneHeight) {
      cursorLineIndex =
          widget.parsedLineCount - widget.paneHeight + widget.resolvedCaret.y;
    } else {
      // 行数少于 paneHeight 时直接用 cursorY（初始状态等）
      cursorLineIndex = widget.resolvedCaret.y;
    }
    final isCaretRow =
        widget.index == cursorLineIndex &&
        widget.mode == TerminalMode.normal &&
        widget.showTerminalCursor &&
        widget.resolvedCaret.draw;

    // 只有链接行且处于可点击模式时才准备 recognizer
    // （在 identical 守卫内只创建一次，闪烁期间复用）。
    final wantsLinkSpan = _hasLinks && _linkTappable;
    if (wantsLinkSpan) {
      _ensureRecognizers();
    }

    // 链接 × 光标行（M3）：外层构建不带 resolver（走缓存路径），
    // 只在 blink builder 内的 lineToTextSpanWithCaret 上传 resolver
    // （避免重复构建、保持树形不变）。
    final LinkTapResolver? outerResolver = wantsLinkSpan && !isCaretRow
        ? _linkTapResolver
        : null;

    final textSpan = widget.content.parser.lineToTextSpan(
      widget.line,
      fontSize: widget.fontSize,
      fontFamily: widget.fontFamily,
      linkTapResolver: outerResolver,
    );

    // 每行的文本 widget
    Widget lineWidget = Text.rich(
      textSpan,
      style: widget.baseTextStyle,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.visible,
    );

    // 光标行：不用 Stack+Positioned 去「合成」光标，
    // 而是直接插到文本布局中的准确位置（Issue #70 的根本处理）。
    // 光标作为零宽内联元素放在字符边界上，
    // 直接落在文本引擎决定的绘制位置上。
    // Phase 4：caret（herdr）不可见、位置未知或超出范围时，
    // 不绘制 MuxPod 侧的光标（draw 开关）。
    if (isCaretRow) {
      // 取该行的纯文本
      final lineText = widget.line.segments.map((s) => s.text).join();

      // 考虑全角字符，把列位置换算成字符偏移
      final lineDisplayWidth = FontCalculator.getTextDisplayWidth(lineText);
      final charOffset = FontCalculator.columnToCharOffset(
        lineText,
        widget.resolvedCaret.x,
      );

      // 光标超出该行文本末尾时（空行或行尾之后）需要补的单元格数
      final padColumns = widget.resolvedCaret.x > lineDisplayWidth
          ? widget.resolvedCaret.x - lineDisplayWidth
          : 0;

      lineWidget = ValueListenableBuilder<bool>(
        valueListenable: widget.caretVisible,
        builder: (context, visible, _) {
          return Text.rich(
            widget.content.parser.lineToTextSpanWithCaret(
              widget.line,
              fontSize: widget.fontSize,
              fontFamily: widget.fontFamily,
              caretCharOffset: charOffset,
              padColumns: padColumns,
              caret: visible
                  ? AnsiDisplayModel.caretSpan(widget.fontSize)
                  : null,
              // H2：blink off 相位（caret == null → 委托 lineToTextSpan）时也
              // 会透传 resolver（渲染器实现）。on/off 两个相位都会触发。
              linkTapResolver: wantsLinkSpan ? _linkTapResolver : null,
            ),
            style: widget.baseTextStyle,
            textScaler: TextScaler.noScaling,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          );
        },
      );
    }

    // 选区高亮: 行的实际排版（RenderParagraph）上取选中字符的矩形，
    // 画在文字上层、半透明（各 span 都有不透明背景色，画在下层看不到）。
    // 选中范围延伸到下一行时画到行尾之外（显示换行被选中）。
    final selectionRange = widget.selectionRange;
    if (selectionRange != null &&
        (selectionRange.start < selectionRange.end ||
            selectionRange.continues)) {
      lineWidget = Stack(
        children: [
          lineWidget,
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _SelectionHighlightPainter(this, selectionRange),
              ),
            ),
          ),
        ],
      );
    }

    // 行背景层（C-001）：带背景色的行涂到行尾，空行涂满整行。
    // 文本保持真实数据，背景画在下层。
    // 背景 Container 用 IgnorePointer 包起来，不抢点击和选择。
    final Color? lineBackground = widget.content.parser
        .effectiveLineBackgroundColor(widget.line);
    if (lineBackground != null) {
      lineWidget = Stack(
        children: [
          // 宽度为 terminalWidth 的背景（把 Stack 作为非 positioned 子节点
          // 固定为 pane 宽度，文本宽度右侧也涂上）。
          IgnorePointer(
            child: SizedBox(
              width: widget.terminalWidth,
              height: widget.lineHeight,
              child: ColoredBox(color: lineBackground),
            ),
          ),
          lineWidget,
        ],
      );
    }

    // 固定宽度容器（水平滚动用）
    if (widget.needsHorizontalScroll) {
      lineWidget = SizedBox(width: widget.terminalWidth, child: lineWidget);
    }

    return lineWidget;
  }
}

/// 选区高亮（半透明，画在文字上层）。
///
/// 绘制时读取本行已布局的 [RenderParagraph]，用与文字完全一致的排版计算
/// 选中字符的矩形（全角 / 半角混排也准确）。
class _SelectionHighlightPainter extends CustomPainter {
  const _SelectionHighlightPainter(this.row, this.range);

  final _AnsiLineRowState row;
  final TerminalLineRange range;

  static final Color _color = DesignColors.primary.withValues(alpha: 0.35);

  @override
  void paint(Canvas canvas, Size size) {
    final paragraph = row._findRenderParagraph();
    if (paragraph == null) return;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: range.start, extentOffset: range.end),
      boxHeightStyle: BoxHeightStyle.max,
      boxWidthStyle: BoxWidthStyle.tight,
    );
    final paint = Paint()..color = _color;
    var right = 0.0;
    for (final box in boxes) {
      canvas.drawRect(
        Rect.fromLTRB(box.left, 0, box.right, size.height),
        paint,
      );
      if (box.right > right) right = box.right;
    }
    if (range.continues) {
      canvas.drawRect(Rect.fromLTRB(right, 0, size.width, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_SelectionHighlightPainter oldDelegate) =>
      oldDelegate.range != range;
}
