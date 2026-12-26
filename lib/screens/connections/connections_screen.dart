/// P3：实现已移至 `connection_list_screen.dart`（按职责拆分）。
///
/// 稳定提供公开入口（[ConnectionsScreen]）的兼容层（不含业务逻辑）。
/// 调用方（home_screen.dart、测试）的 import 路径保持不变。
/// 注：拆分时改为 public 的 `ConnectionCard` 等通过 import 引入，
/// 不会被本文件再导出（Dart 的 import 不会自动 re-export）→ 不会
/// 经由本 shim 泄漏给外部。
/// 避免相互循环依赖：`currentTabProvider` 从独立的导航模块
/// `navigation/current_tab_provider.dart` 引入，而非 home_screen.dart。
library;

export 'connection_list_screen.dart';
