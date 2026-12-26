/// Markdown 预览界面的对外公开导出入口（轻量 re-export）。
///
/// 为按职责拆分（P3 设计），实现主体已移至子目录：
/// - `markdown_preview/markdown_preview_screen.dart`：界面与单一状态所有者
/// - `markdown_preview/markdown_preview_body.dart`：状态到视图的渲染层
/// - `markdown_preview/markdown_code_block.dart`：围栏代码块渲染
/// - `markdown_preview/markdown_scroll_keys.dart`：滚动稳定键（中立模块）
library;

export 'markdown_preview/markdown_code_block.dart' show MarkdownCodeBlock;
export 'markdown_preview/markdown_preview_screen.dart'
    show MarkdownPreviewScreen;
