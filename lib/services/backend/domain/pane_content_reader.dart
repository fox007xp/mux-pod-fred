/// 窗格内容读取的统一领域接口。
///
/// 屏蔽 tmux（`TmuxPaneContentReader`）与 herdr（`HerdrPaneContentReader`）
/// 在后端差异（光标位置、模式、尺寸是否存在）上的不同，使展示核心
/// （`AnsiTextView` / 轮询循环）能用同一套代码处理两种后端。
/// 在两种后端上都能复用。
library;

import 'pane_frame_reader.dart';
import 'pane_read.dart';

/// 窗格按字符单元格计算的尺寸信息。
///
/// 未知时为 null（用类型消除原先 `width=0` 时「缺失值还是真实值」的歧义，
/// 属针对 bug1 的根本修复）。
class PaneGeometry {
  /// 字符宽度（列数，按字符单元格计）。
  final int width;

  /// 字符高度（行数，按字符单元格计）。
  final int height;

  const PaneGeometry({required this.width, required this.height});

  @override
  String toString() => 'PaneGeometry(${width}x$height)';
}

/// 窗格内容读取结果的统一领域快照。
///
/// herdr 不提供光标位置与模式，因此这两项以 0 / 空字符串作为默认值返回。
/// 尺寸未知时 [geometry] 返回 null（显示侧回退为默认的 80x24）。
/// （显示侧会回退到默认的 80x24 尺寸）。
class MultiplexerPaneSnapshot {
  /// 用于显示的原始文本（可能包含 ANSI 转义序列）。
  final String content;

  /// 窗格的字符单元格尺寸（未知时为 null）。
  final PaneGeometry? geometry;

  /// 光标 X 坐标（从 0 开始，未知时为 0）。
  final int cursorX;

  /// 光标 Y 坐标（从 0 开始，未知时为 0）。
  final int cursorY;

  /// 模式字符串（如 tmux copy-mode；不支持的后端返回空字符串）。
  final String paneMode;

  /// 内容是否包含 ANSI 转义序列。
  final bool hasAnsi;

  /// herdr 光标信息（caret）。其它后端或未获取时为 null
  /// （回退使用原有的 cursorX / cursorY 契约）。
  final PaneCaret? caret;

  /// herdr 普通显示模式的超链接信息。其它后端、未获取到或功能关闭时
  /// 为 null（不影响现有字段）。
  final PaneHyperlinks? hyperlinks;

  const MultiplexerPaneSnapshot({
    required this.content,
    this.geometry,
    this.cursorX = 0,
    this.cursorY = 0,
    this.paneMode = '',
    this.hasAnsi = false,
    this.caret,
    this.hyperlinks,
  });

  /// 向后兼容：字符宽度（未知时为 0）。
  ///
  /// 新代码请使用 [geometry]；此项仅为兼容用 0 表示未知的旧形式保留。
  int get width => geometry?.width ?? 0;

  /// 向后兼容：字符高度（未知时为 0）。
  int get height => geometry?.height ?? 0;

  @override
  String toString() =>
      'MultiplexerPaneSnapshot(${geometry?.toString() ?? 'unknown'}, '
      '${content.length} chars, cursor=$cursorX,$cursorY, mode="$paneMode", '
      'ansi: $hasAnsi)';
}

/// 窗格内容读取抽象接口。
///
/// 显示核心仅依赖本抽象。读取失败时抛出异常
/// （`TmuxCommandException` / `HerdrCommandException`）。
abstract interface class PaneContentReader {
  /// 按 [request] 读取窗格内容。
  ///
  /// 通过 [PaneReadRequest.purpose] 明确区分实时或回滚读取目的，
  /// 通过 [PaneReadRequest.maxLines] 指定获取行数上限。不再按行数的正负或大小
  /// 隐式判断含义（针对 bug4 的根本修复）。
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request);
}
