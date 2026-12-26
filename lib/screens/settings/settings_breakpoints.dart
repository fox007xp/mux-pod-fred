/// 定义设置页面布局分支的常量组。
abstract final class SettingsBreakpoints {
  /// 逻辑宽度达到该值时切换为 master / detail 双 pane 显示。
  ///
  /// 依据：master pane 280 + detail pane 最小操作宽度 320 = 600。
  /// 与 Material 3 的 compact(<600) / medium(>=600) 分界一致。
  /// 测试（settings_breakpoints_test.dart）也会引用。
  static const double masterDetail = 600.0;
}
