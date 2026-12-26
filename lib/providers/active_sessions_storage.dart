import 'dart:convert';
import 'dart:developer' as developer;

import 'package:shared_preferences/shared_preferences.dart';

import 'active_session.dart';

/// 活跃会话列表的持久化（向 SharedPreferences 执行 load / save）。
///
/// 保存串行队列（[_saveFuture] 链）的持有者。仅供应用内部使用
/// （internal）。测试通过 notifier 的公开方法进行验证。
class ActiveSessionsStorage {
  static const String storageKey = 'active_sessions';

  /// 用于将持久化写入串行化的 Future 链。
  Future<void>? _saveFuture;

  // inventory: PROV-ACTIVE-024
  /// 从存储读取会话信息
  Future<List<ActiveSession>?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = prefs.getString(storageKey);
      if (jsonStr != null) {
        final jsonList = jsonDecode(jsonStr) as List<dynamic>;
        return jsonList
            .map((json) => ActiveSession.fromJson(json as Map<String, dynamic>))
            .toList();
      }
      return null;
    } catch (e) {
      // 忽略读取错误（例如首次启动时）
      return null;
    }
  }

  // inventory: PROV-ACTIVE-025
  /// 将会话信息保存到存储。
  ///
  /// 为避免多个异步写入同时执行，通过 [_saveFuture] 链
  /// 串行化执行。保存错误记录日志，不阻塞后续写入。
  Future<void> save(List<ActiveSession> sessions) async {
    final save = _enqueueSave(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final jsonList = sessions.map((s) => s.toJson()).toList();
        await prefs.setString(storageKey, jsonEncode(jsonList));
      } catch (e) {
        developer.log(
          'ActiveSessions save error: $e',
          name: 'ActiveSessionsProvider',
          error: e,
        );
      }
    });
    await save;
  }

  /// 将保存任务加入串行队列。
  Future<void> _enqueueSave(Future<void> Function() operation) {
    final previous = _saveFuture ?? Future.value();
    final current = previous.then(
      (_) => operation(),
      onError: (_) => operation(),
    );
    _saveFuture = current;
    return current;
  }
}
