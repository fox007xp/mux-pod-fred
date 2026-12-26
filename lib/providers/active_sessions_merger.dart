import '../services/backend/domain/multiplexer_backend.dart';
import '../services/backend/domain/multiplexer_session.dart';
import 'active_session.dart';

/// 按连接维度的 session 差分合并与历史继承（纯函数）。
///
/// 构建既有保持映射、以 sessionId 为优先键、处理 legacy（sessionId 为 null）
/// 条目的 adopting 判定（仅当同名标签唯一时），并防止重复继承。
/// 接收既有列表、新列表、连接信息与 `now`，返回新列表。
/// 仅应用内使用（internal）。
class ActiveSessionsMerger {
  /// 返回用通用 domain 模型更新后的连接 session 列表。
  ///
  /// 保留既有 session 的 lastWindowIndex/lastPaneId/lastAccessedAt。
  List<ActiveSession> merge({
    required List<ActiveSession> currentSessions,
    required String connectionId,
    required String connectionName,
    required String host,
    required List<MultiplexerSession> sessions,
    MultiplexerBackendKind backend = MultiplexerBackendKind.tmux,
    required DateTime now,
  }) {
    // 把既有 session 信息存进映射
    // 键取 sessionId ?? sessionName（ID 优先），这样可以避免同名标签
    // （herdr 的 "tmp" w3/w4）的历史被互相错误继承。
    final connectionSessions = currentSessions
        .where((s) => s.connectionId == connectionId)
        .toList();
    final existingMap = <String, ActiveSession>{};
    for (final s in connectionSessions) {
      existingMap[s.sessionId ?? s.sessionName] = s;
    }

    // 旧数据迁移：sessionId 引入之前的条目（sessionId == null）中，
    // 同名标签（sessionName）唯一的那些，连同历史一起迁到新数据的 ID 键上；
    // 同名标签存在多个时（herdr 的 "tmp" w3/w4 两个都是
    // 以 sessionId: null 保存的旧数据）无法唯一确定对应关系，
    // 因此不做迁移（旧条目按 replace 语义被丢弃）。
    final legacyLabelCounts = <String, int>{};
    for (final s in connectionSessions) {
      if (s.sessionId == null) {
        legacyLabelCounts[s.sessionName] =
            (legacyLabelCounts[s.sessionName] ?? 0) + 1;
      }
    }

    // 保留其他连接的 session
    final otherSessions = currentSessions
        .where((s) => s.connectionId != connectionId)
        .toList();

    // 迁移中已 adopting 的旧条目的键（防止重复继承）。
    final adoptedLegacyKeys = <String>{};

    final newSessions = sessions.map((ms) {
      var existing = existingMap[ms.id ?? ms.name];
      // 旧条目（sessionId: null）→ 新数据（带 sessionId）的继承：
      // 只有在 ID 键未命中、且标签匹配的旧条目唯一时，
      // 才 adopting 该旧条目，并把历史（connectedAt / lastAccessedAt /
      // lastWindowIndex / lastPaneId）继承到新条目上。
      // 已 adopting 的旧条目不再复用于之后的新条目
      // （防止新数据侧也有多个同名标签时，历史被重复继承）。
      if (existing == null && ms.id != null) {
        final legacy = existingMap[ms.name];
        if (legacy != null &&
            legacy.sessionId == null &&
            legacyLabelCounts[ms.name] == 1 &&
            !adoptedLegacyKeys.contains(legacy.key)) {
          existing = legacy;
          adoptedLegacyKeys.add(legacy.key);
        }
      }
      return ActiveSession(
        connectionId: connectionId,
        connectionName: connectionName,
        host: host,
        sessionName: ms.name,
        sessionId: ms.id,
        windowCount: ms.windowCount,
        connectedAt: existing?.connectedAt ?? now,
        isAttached: ms.attached,
        backend: backend,
        lastWindowIndex: existing?.lastWindowIndex,
        lastPaneId: existing?.lastPaneId,
        lastAccessedAt: existing?.lastAccessedAt,
      );
    }).toList();

    return [...otherSessions, ...newSessions];
  }
}
