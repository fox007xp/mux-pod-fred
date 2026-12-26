import 'package:flutter/material.dart';

/// Markdown 预览页 Raw/Rendered 各视图用的稳定滚动 key。
///
/// 画面本体（`markdown_preview/markdown_preview_screen.dart`）与展示层
/// （`markdown_preview/markdown_preview_body.dart`）双方都会引用，
/// 是中立值。不依赖 screens 下的其他文件（防止相互循环引用）。
/// `MarkdownPreviewScreen.rawScrollKey` / `.renderedScrollKey`（测试中的
/// 类静态引用）定义为委托到该 const 值的 getter。
abstract final class MarkdownScrollKeys {
  static const Key rawScrollKey = Key('mdScrollRaw');
  static const Key renderedScrollKey = Key('mdScrollRendered');
}
