import 'connection.dart';

/// 连接列表页的状态模型
class ConnectionsState {
  final List<Connection> connections;
  final bool isLoading;
  final String? error;

  /// 未能成功解析的损坏记录列表。
  final List<CorruptedConnection> corruptedRecords;

  /// 面向用户的非敏感警告（如迁移失败或损坏记录）。
  final String? warning;

  static const Object _kKeepSentinel = Object();

  const ConnectionsState({
    this.connections = const [],
    this.isLoading = false,
    this.error,
    this.corruptedRecords = const [],
    this.warning,
  });

  ConnectionsState copyWith({
    List<Connection>? connections,
    bool? isLoading,
    String? error,
    List<CorruptedConnection>? corruptedRecords,
    Object? warning = _kKeepSentinel,
  }) {
    return ConnectionsState(
      connections: connections ?? this.connections,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      corruptedRecords: corruptedRecords ?? this.corruptedRecords,
      warning: warning == _kKeepSentinel ? this.warning : warning as String?,
    );
  }
}
