import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/backend/domain/multiplexer_backend.dart';
import '../services/backend/domain/multiplexer_session.dart';
import '../services/tmux/tmux_models.dart';
import '../services/tmux/tmux_to_domain.dart';
import 'active_session.dart';
import 'active_sessions_merger.dart';
import 'active_sessions_state.dart';
import 'active_sessions_storage.dart';

// inventory: PROV-ACTIVE-022
/// 管理当前活跃会话的 Notifier
class ActiveSessionsNotifier extends Notifier<ActiveSessionsState> {
  /// 会话列表持久化（串行保存队列由 storage 持有）。
  late final ActiveSessionsStorage _storage = ActiveSessionsStorage();

  /// 按连接维度合并会话差异列表（纯函数）。
  late final ActiveSessionsMerger _merger = ActiveSessionsMerger();

  @override
  // inventory: PROV-ACTIVE-023
  // inventory: LEGACY-0018
  ActiveSessionsState build() {
    // 初始化时从持久化存储加载
    _loadFromStorage();
    return const ActiveSessionsState();
  }

  /// 从持久化存储读取会话信息
  Future<void> _loadFromStorage() async {
    final sessions = await _storage.load();
    if (sessions != null) {
      state = state.copyWith(sessions: sessions);
    }
  }

  // inventory: PROV-ACTIVE-026
  // inventory: LEGACY-0019
  /// 新增或更新会话
  void addOrUpdateSession({
    required String connectionId,
    required String connectionName,
    required String host,
    required String sessionName,
    String? sessionId,
    required int windowCount,
    bool isAttached = true,
    int? lastWindowIndex,
    String? lastPaneId,
  }) {
    final key = '$connectionId:${sessionId ?? sessionName}';
    final existingIndex = state.sessions.indexWhere((s) => s.key == key);

    final existingSession = existingIndex >= 0
        ? state.sessions[existingIndex]
        : null;
    final now = DateTime.now();

    final session = ActiveSession(
      connectionId: connectionId,
      connectionName: connectionName,
      host: host,
      sessionName: sessionName,
      sessionId: sessionId,
      windowCount: windowCount,
      connectedAt: existingSession?.connectedAt ?? now,
      isAttached: isAttached,
      lastWindowIndex: lastWindowIndex ?? existingSession?.lastWindowIndex,
      lastPaneId: lastPaneId ?? existingSession?.lastPaneId,
      lastAccessedAt: isAttached ? now : existingSession?.lastAccessedAt,
    );

    final sessions = [...state.sessions];
    if (existingIndex >= 0) {
      sessions[existingIndex] = session;
    } else {
      sessions.add(session);
    }

    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-027
  // inventory: LEGACY-0020
  /// 更新会话最后停留的窗格信息
  void updateLastPane({
    required String connectionId,
    required String sessionName,
    String? sessionId,
    required int windowIndex,
    required String paneId,
  }) {
    final key = '$connectionId:${sessionId ?? sessionName}';
    final existingIndex = state.sessions.indexWhere((s) => s.key == key);
    if (existingIndex < 0) return;

    final sessions = [...state.sessions];
    sessions[existingIndex] = sessions[existingIndex].copyWith(
      lastWindowIndex: windowIndex,
      lastPaneId: paneId,
      lastAccessedAt: DateTime.now(),
    );

    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-028
  // inventory: LEGACY-0021
  /// 更新会话窗口数（用于新建/删除窗口后的同步）
  void updateWindowCount(
    String connectionId,
    String sessionName,
    int windowCount, {
    String? sessionId,
  }) {
    final key = '$connectionId:${sessionId ?? sessionName}';
    final existingIndex = state.sessions.indexWhere((s) => s.key == key);
    if (existingIndex < 0) return;
    if (state.sessions[existingIndex].windowCount == windowCount) return;
    final sessions = [...state.sessions];
    sessions[existingIndex] = sessions[existingIndex].copyWith(
      windowCount: windowCount,
    );
    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-029
  // inventory: LEGACY-0022
  /// 打开会话时更新最后访问时间
  void touchSession(
    String connectionId,
    String sessionName, {
    String? sessionId,
  }) {
    final key = '$connectionId:${sessionId ?? sessionName}';
    final existingIndex = state.sessions.indexWhere((s) => s.key == key);
    if (existingIndex < 0) return;

    final sessions = [...state.sessions];
    sessions[existingIndex] = sessions[existingIndex].copyWith(
      lastAccessedAt: DateTime.now(),
    );

    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-030
  // inventory: LEGACY-0023
  /// 更新指定连接的会话列表（由 tmux 会话列表同步）
  /// 保留已有会话的 lastWindowIndex/lastPaneId/lastAccessedAt 字段
  void updateSessionsForConnection({
    required String connectionId,
    required String connectionName,
    required String host,
    required List<TmuxSession> tmuxSessions,
  }) {
    updateSessionsFromDomain(
      connectionId: connectionId,
      connectionName: connectionName,
      host: host,
      sessions: tmuxSessions.map((ts) => ts.toDomain()).toList(),
    );
  }

  /// 从通用 domain 模型更新某连接下的会话列表。
  ///
  /// tmux 和 herdr 后端都能通过 [MultiplexerSession] 注册。
  /// 保留已有会话的 lastWindowIndex/lastPaneId/lastAccessedAt 字段。
  /// 具体合并逻辑由 [ActiveSessionsMerger]（纯函数）承担。
  void updateSessionsFromDomain({
    required String connectionId,
    required String connectionName,
    required String host,
    required List<MultiplexerSession> sessions,
    MultiplexerBackendKind backend = MultiplexerBackendKind.tmux,
  }) {
    final merged = _merger.merge(
      currentSessions: state.sessions,
      connectionId: connectionId,
      connectionName: connectionName,
      host: host,
      sessions: sessions,
      backend: backend,
      now: DateTime.now(),
    );
    state = state.copyWith(sessions: merged);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-031
  // inventory: LEGACY-0024
  /// 设置当前选中的会话
  void setCurrentSession(
    String connectionId,
    String sessionName, {
    String? sessionId,
  }) {
    state = state.copyWith(
      currentSessionKey: '$connectionId:${sessionId ?? sessionName}',
    );
  }

  // inventory: PROV-ACTIVE-032
  /// 清空当前选中的会话
  void clearCurrentSession() {
    state = state.copyWith(clearCurrentSession: true);
  }

  // inventory: PROV-ACTIVE-033
  // inventory: LEGACY-0026
  /// 显式关闭会话（删除记录）
  void closeSession(
    String connectionId,
    String sessionName, {
    String? sessionId,
  }) {
    final targetKey = '$connectionId:${sessionId ?? sessionName}';
    final sessions = state.sessions.where((s) => s.key != targetKey).toList();
    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-034
  // inventory: LEGACY-0027
  /// 删除会话（closeSession 的别名）
  void removeSession(
    String connectionId,
    String sessionName, {
    String? sessionId,
  }) {
    closeSession(connectionId, sessionName, sessionId: sessionId);
  }

  // inventory: PROV-ACTIVE-035
  // inventory: LEGACY-0028
  /// 删除指定连接下的所有会话记录
  void removeSessionsForConnection(String connectionId) {
    final sessions = state.sessions
        .where((s) => s.connectionId != connectionId)
        .toList();
    state = state.copyWith(sessions: sessions);
    _storage.save(state.sessions);
  }

  // inventory: PROV-ACTIVE-036
  // inventory: LEGACY-0029
  /// 清空全部会话记录
  void clear() {
    state = const ActiveSessionsState();
    _storage.save(state.sessions);
  }
}

// inventory: PROV-ACTIVE-037
/// 活跃会话 Provider
final activeSessionsProvider =
    NotifierProvider<ActiveSessionsNotifier, ActiveSessionsState>(() {
      return ActiveSessionsNotifier();
    });
