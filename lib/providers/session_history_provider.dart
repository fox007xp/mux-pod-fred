import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'active_session_provider.dart';

/// 按最后访问时间排序的会话历史 provider
/// 按 lastAccessedAt 降序排列（最新在最前）
final sessionHistoryProvider = Provider<List<ActiveSession>>((ref) {
  final state = ref.watch(activeSessionsProvider);

  final sorted = [...state.sessions]
    ..sort((a, b) {
      // 没有 lastAccessedAt 时回退使用 connectedAt
      final aTime = a.lastAccessedAt ?? a.connectedAt;
      final bTime = b.lastAccessedAt ?? b.connectedAt;
      return bTime.compareTo(aTime); // 降序
    });

  return sorted;
});
