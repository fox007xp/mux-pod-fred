// inventory: TERM-SCREEN-002
// 管理轮询高频更新的终端显示数据的不可变模型。
// 用 ValueNotifier 管理，避免触发父 widget 的 setState()。
import '../../../services/backend/domain/pane_frame_reader.dart';

/// 由轮询频繁更新的终端显示数据。
// inventory: LEGACY-0059
class TerminalViewData {
  // inventory: LEGACY-0060
  final String content;
  // inventory: LEGACY-0061
  final int paneWidth;
  // inventory: LEGACY-0062
  final int paneHeight;

  /// herdr 光标信息（Phase 4）。为 null 时 AnsiTextView 沿用旧的
  /// 使用 cursorX/cursorY（tmux 等）。切换 pane 或设置关闭时显式
  /// 重置回 null（不显示旧 pane 的光标）。
  final PaneCaret? caret;

  /// herdr 常规显示的链接信息。为 null 时 AnsiTextView 不叠加链接
  /// 不额外叠加链接（仅用解析器自带的 OSC 8 链接）。切换 pane 或关闭设置时
  /// 时显式重置为 null（不显示旧 pane 的链接，与光标相同的
  /// 契約）。
  final PaneHyperlinks? hyperlinks;

  const TerminalViewData({
    this.content = '',
    this.paneWidth = 80,
    this.paneHeight = 24,
    this.caret,
    this.hyperlinks,
  });

  /// 在 copyWith 中显式清空可空字段（[caret] / [hyperlinks]）
  /// 用于支持重置回 null 的哨兵值（未指定 = 保持现状）。
  /// 传 null = 清空）。
  static const Object _unset = Object();

  TerminalViewData copyWith({
    String? content,
    int? paneWidth,
    int? paneHeight,
    Object? caret = _unset,
    Object? hyperlinks = _unset,
  }) => TerminalViewData(
    content: content ?? this.content,
    paneWidth: paneWidth ?? this.paneWidth,
    paneHeight: paneHeight ?? this.paneHeight,
    caret: identical(caret, _unset) ? this.caret : caret as PaneCaret?,
    hyperlinks: identical(hyperlinks, _unset)
        ? this.hyperlinks
        : hyperlinks as PaneHyperlinks?,
  );
}

/// 光标值的相等比较（轻量字段逐一比对）。
///
/// 同一实例时直接返回 true 不比较字段（poll 快速路径）。
bool caretEquals(PaneCaret? a, PaneCaret? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.x == b.x &&
      a.y == b.y &&
      a.visible == b.visible &&
      a.shape == b.shape &&
      a.frameWidth == b.frameWidth &&
      a.frameHeight == b.frameHeight;
}

/// 链接解析结果的相等比较（轻量字段比对）。
///
/// 同一实例直接返回 true 不比较字段（poll 快速路径）。[PaneHyperlinks]
/// 不重写 `==`/`hashCode`，因此采用与 [caretEquals] 相同的顶层
/// 以函数形式提供。
bool paneHyperlinksEquals(PaneHyperlinks? a, PaneHyperlinks? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  if (a.frameWidth != b.frameWidth ||
      a.frameHeight != b.frameHeight ||
      a.truncated != b.truncated ||
      a.links.length != b.links.length ||
      a.rowFingerprints.length != b.rowFingerprints.length) {
    return false;
  }
  for (var i = 0; i < a.links.length; i++) {
    final linkA = a.links[i];
    final linkB = b.links[i];
    if (linkA.url != linkB.url || linkA.ranges.length != linkB.ranges.length) {
      return false;
    }
    for (var j = 0; j < linkA.ranges.length; j++) {
      final rangeA = linkA.ranges[j];
      final rangeB = linkB.ranges[j];
      if (rangeA.row != rangeB.row ||
          rangeA.startCol != rangeB.startCol ||
          rangeA.endCol != rangeB.endCol) {
        return false;
      }
    }
  }
  for (final entry in a.rowFingerprints.entries) {
    if (b.rowFingerprints[entry.key] != entry.value) return false;
  }
  return true;
}
