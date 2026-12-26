/// 提供连接设置相关公开接口的 compat layer。
///
/// 实现已按职责迁移到下列文件，这里只做 re-export
/// （不含任何逻辑）。
///
/// - 模型: `connection.dart`
/// - 状态: `connections_state.dart`
/// - 持久化: `connection_storage.dart`
/// - 管理（Notifier）: `connections_notifier.dart`
/// - UI 状态: `connection_ui_state.dart`
/// - 派生视图: `connection_selectors.dart`
library;

export 'connection.dart';
export 'connection_selectors.dart';
export 'connection_storage.dart';
export 'connection_ui_state.dart';
export 'connections_notifier.dart';
export 'connections_state.dart';
