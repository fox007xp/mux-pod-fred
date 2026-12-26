import 'dart:convert';
import 'dart:developer' as developer;

import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/connection/connection_migration.dart';
import '../services/keychain/secure_storage.dart';
import 'connection.dart';
import 'connections_state.dart';

/// 连接配置的持久化读写。
///
/// SecureStorage 读写、从 SharedPreferences 迁移复制、
/// 负责执行 ConnectionMigration、收集损坏记录并组装警告文案。
/// 仅负责 JSON 转换与持久化细节。应用内部专用（internal）。
class ConnectionStorage {
  static const String storageKey = 'connections';

  /// 读取连接列表并返回加载后的 [ConnectionsState]。
  ///
  /// l10n 传入加载时已解析好的 [AppLocalizations]（委托来源
  /// 保持解析 [lookupL10n] 结果的现有行为）。
  Future<ConnectionsState> load(AppLocalizations l10n) async {
    developer.log('_loadConnections() started', name: 'ConnectionsProvider');
    try {
      final secure = SecureStorageService();
      String? jsonString = await secure.readValue(storageKey);

      // 从旧版 SharedPreferences 迁移数据
      SharedPreferences? prefs;
      var fromSharedPreferences = false;
      if (jsonString == null) {
        prefs = await SharedPreferences.getInstance();
        final sharedPrefsJson = prefs.getString(storageKey);
        if (sharedPrefsJson != null) {
          await secure.writeValue(storageKey, sharedPrefsJson);
          jsonString = sharedPrefsJson;
          fromSharedPreferences = true;
          developer.log(
            'Copied connections from SharedPreferences to secure storage for migration',
            name: 'ConnectionsProvider',
          );
        }
      }

      developer.log(
        'JSON from storage: ${jsonString != null ? 'exists' : 'null'}',
        name: 'ConnectionsProvider',
      );

      // 从旧 tmuxPath 字段迁移到 multiplexer 配置
      final migrationResult = await ConnectionMigration.migrate(
        secure: secure,
        sourceJson: jsonString,
        l10n: l10n,
      );

      // SharedPreferences 的副本在 schema 迁移成功后再删除
      if (fromSharedPreferences &&
          migrationResult.error == null &&
          migrationResult.json != null) {
        await prefs?.remove(storageKey);
        developer.log(
          'Removed migrated SharedPreferences copy',
          name: 'ConnectionsProvider',
        );
      }

      if (migrationResult.error != null && migrationResult.json == null) {
        developer.log(
          'Migration error: ${migrationResult.error}',
          name: 'ConnectionsProvider',
        );
        return ConnectionsState(
          error: migrationResult.error,
          warning: migrationResult.warning,
        );
      }

      jsonString = migrationResult.json;

      if (jsonString != null) {
        final jsonList = jsonDecode(jsonString) as List<dynamic>;
        final connections = <Connection>[];
        final corruptedRecords = <CorruptedConnection>[];

        for (final record in jsonList) {
          try {
            if (record is! Map<String, dynamic>) {
              throw FormatException('Record is not a JSON object');
            }
            connections.add(Connection.fromJson(record));
          } catch (e, stackTrace) {
            developer.log(
              'Corrupted connection record: $e',
              name: 'ConnectionsProvider',
              error: e,
              stackTrace: stackTrace,
            );
            final id = record is Map<String, dynamic>
                ? record['id'] as String?
                : null;
            corruptedRecords.add(
              CorruptedConnection(
                id: id,
                reason: l10n.connCorruptedRecordReason('$e'),
                rawJson: record is Map<String, dynamic> ? record : null,
              ),
            );
          }
        }

        developer.log(
          'Loaded ${connections.length} healthy and ${corruptedRecords.length} corrupted connection records from storage',
          name: 'ConnectionsProvider',
        );

        // 按最后连接时间降序排列
        connections.sort((a, b) {
          final aTime = a.lastConnectedAt ?? a.createdAt;
          final bTime = b.lastConnectedAt ?? b.createdAt;
          return bTime.compareTo(aTime);
        });

        String? warning;
        if (corruptedRecords.isNotEmpty) {
          warning = l10n.connCorruptedWarning(corruptedRecords.length);
        }
        if (migrationResult.warning != null) {
          warning = warning == null
              ? migrationResult.warning
              : '$warning ${migrationResult.warning}';
        }

        developer.log(
          'State updated with ${connections.length} connections, ${corruptedRecords.length} corrupted records',
          name: 'ConnectionsProvider',
        );
        return ConnectionsState(
          connections: connections,
          corruptedRecords: corruptedRecords,
          warning: warning,
          error: migrationResult.error,
        );
      }

      developer.log(
        'No saved connections, initialized empty state',
        name: 'ConnectionsProvider',
      );
      return ConnectionsState(warning: migrationResult.warning);
    } catch (e, stackTrace) {
      developer.log(
        'Error loading connections: $e',
        name: 'ConnectionsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      return ConnectionsState(error: e.toString());
    }
  }

  /// 将连接列表保存到安全存储 SecureStorage。
  Future<void> save(List<Connection> connections) async {
    final secure = SecureStorageService();
    final jsonList = connections.map((c) => c.toJson()).toList();
    await secure.writeValue(storageKey, jsonEncode(jsonList));
  }
}
