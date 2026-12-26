/// 尺寸调整结果（绝对 cols/rows）的不可变值对象。
///
/// 作为 tmux / herdr 尺寸调整对话框共用的返回类型。与 UI 部件（如预设按钮）
/// 解耦，独立承担纯模型职责。
class ResizeResult {
  final int cols;
  final int rows;
  const ResizeResult({required this.cols, required this.rows});
}
