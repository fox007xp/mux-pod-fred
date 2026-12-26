import 'package:flutter/widgets.dart';

import '../widgets/ansi_text_view.dart' show AnsiTextViewState;

/// 以 `GlobalKey<AnsiTextViewState>` 作为唯一入口对外暴露 viewport 操作
/// 中立 seam。
///
/// 把 HEAD 中直接调用 `_ansiTextViewKey.currentState?.…` 的 9 处
/// 汇总到这里。所有调用保持 `?.` 的 null 容忍（`AnsiTextView`
/// 组装前、销毁后都是无害的 no-op）。
class TerminalViewportPort {
  TerminalViewportPort(this.widgetKey);

  /// 传给 `AnsiTextView(key: …)` 的 GlobalKey（root build 使用）。
  final GlobalKey<AnsiTextViewState> widgetKey;

  AnsiTextViewState? get _view => widgetKey.currentState;

  /// 滚动到末尾（即时委托给 AnsiTextView 的 `scrollToBottom`）。
  Future<void> scrollToBottom() async {
    await _view?.scrollToBottom();
  }

  /// 按距顶部的行数校正位置（即时委托给 `jumpToLineFromTop`）。
  void jumpToLineFromTop(int lineIndex) => _view?.jumpToLineFromTop(lineIndex);

  /// 跳到最底部并保持跟随（即时委托给 `followToBottom`，session 侧使用）。
  void followToBottom() => _view?.followToBottom();

  /// 滚动到 caret 位置（**即时、Raw**。C1 的 guarded 版本是
  /// `TerminalScrollFollowController.scrollToCaret` 提供的另一个方法）。
  void scrollToCaret() => _view?.scrollToCaret();

  /// 重置缩放（ui 菜单的 `resetZoom` 使用）。
  void resetZoom() => _view?.resetZoom();

  /// 当前正在绘制的行范围（顶部、底部的行索引 `[i_top, i_bot]`。
  /// 即时委托给 `AnsiTextView.visibleLineRange`）。`AnsiTextView`
  /// 组装前、销毁后、布局未确定时为 `null`。
  ({int top, int bottom})? visibleLineRange() => _view?.visibleLineRange();

  /// 最近正文中的纯文本行（`HerdrScrollbackLinkReader.
  /// bodyLinesFor` 使用。即时委托给 `AnsiTextView.bodyLineTexts`）。
  /// `AnsiTextView` 组装前、销毁后为 `null`。
  List<String>? bodyLineTexts() => _view?.bodyLineTexts();
}
