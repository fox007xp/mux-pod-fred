/// 尺寸调整对话框的聚合导出（仅为兼容保留的轻量转发）。
///
/// 具体实现已在按职责拆分（P2）时移入 `resize/` 子目录。
/// 本文件不含业务逻辑，仅为保持与现有引用方（terminal_screen.dart、
/// resize_dialog_test.dart）的 import 路径兼容而维持原有导出面
/// （类名与方法签名不变）。
///
/// 各符号的实际实现位置：
/// - [ResizeResult] → `resize/resize_result.dart`
/// - [HerdrResizePaneDialog] → `resize/herdr_pane_resize_dialog.dart`
/// - [ResizePaneDialog] → `resize/pane_resize_dialog.dart`
/// - [ResizeWindowDialog] → `resize/window_resize_dialog.dart`
/// - [HerdrResizeTerminalDialog] → `resize/herdr_terminal_resize_dialog.dart`
library;

export 'resize/herdr_pane_resize_dialog.dart';
export 'resize/herdr_terminal_resize_dialog.dart';
export 'resize/pane_resize_dialog.dart';
export 'resize/resize_result.dart';
export 'resize/window_resize_dialog.dart';
