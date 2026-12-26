/// 导出活跃会话相关公开接口的兼容层。
///
/// 实现已按职责拆分到以下文件，此处只做 re-export 兼容导出
/// 执行（本身不含业务逻辑）。
///
/// - 模型文件：`active_session.dart`
/// - 状態: `active_sessions_state.dart`
/// - 持久化: `active_sessions_storage.dart`
/// - 差异合并：`active_sessions_merger.dart`
/// - 管理（Notifier）: `active_sessions_notifier.dart`
library;

export 'active_session.dart';
export 'active_sessions_merger.dart';
export 'active_sessions_notifier.dart';
export 'active_sessions_state.dart';
export 'active_sessions_storage.dart';
