import 'dart:convert';

import '../../l10n/app_localizations.dart';
import '../backend/multiplexer_config.dart';
import '../keychain/secure_storage.dart';
import 'connection_storage_schema.dart';

/// 连接设置的迁移结果。
class ConnectionMigrationResult {
  /// 最终应当读取的 JSON 字符串。
  final String? json;

  /// 给用户的警告（不含敏感信息）。
  final String? warning;

  /// 给用户的错误（不含敏感信息）。
  final String? error;

  const ConnectionMigrationResult({this.json, this.warning, this.error});

  @override
  String toString() {
    return 'ConnectionMigrationResult(json: ${json != null ? '...' : null}, warning: $warning, error: $error)';
  }
}

/// 把连接设置从旧的 `tmuxPath` 迁移到 `multiplexer` 格式。
///
/// `storageSchemaVersion == [ConnectionStorageSchema.current]` 的记录
/// 视为新格式（保留兼容 downgrade 的 `tmuxPath`），跳过 migration。
/// 只针对旧格式记录，具备 backup / rollback / recovery，
/// 保证原子性。
class ConnectionMigration {
  static const String _storageKey = 'connections';
  static const String _backupKey = 'connections_backup_v2';

  ConnectionMigration._();

  /// 把 [sourceJson] 迁移到 `multiplexer` 格式。
  ///
  /// 用 [secure] 读写 backup / primary。
  /// [sourceJson] 为 null 时返回空结果。
  static Future<ConnectionMigrationResult> migrate({
    required SecureStorageService secure,
    required String? sourceJson,
    AppLocalizations? l10n,
  }) async {
    if (sourceJson == null) {
      // 若残留有旧的 backup 则先删除
      await _deleteStaleBackup(secure);
      return const ConnectionMigrationResult(json: null);
    }

    // 1. read source（调用方已读取）
    // 2. validate source
    List<dynamic>? sourceList;
    try {
      final decoded = jsonDecode(sourceJson);
      if (decoded is! List) {
        throw FormatException('Stored connections is not a JSON list');
      }
      sourceList = decoded;
    } catch (e) {
      // Source invalid; try backup
      return _recoverFromBackup(secure, e, l10n: l10n);
    }

    // 检查是否需要迁移
    final needsMigration = _listNeedsMigration(sourceList);
    if (!needsMigration) {
      await _deleteStaleBackup(secure);
      return ConnectionMigrationResult(json: sourceJson);
    }

    // 3. write backup
    try {
      await secure.writeValue(_backupKey, sourceJson);
    } catch (e) {
      return ConnectionMigrationResult(
        json: sourceJson,
        error:
            l10n?.connMigrationBackupCreateFailed ??
            'Failed to create backup before migration. Primary storage was not changed.',
        warning:
            l10n?.connMigrationBackupCreateFailedWarning('$e') ??
            'Migration backup creation failed: $e',
      );
    }

    // 4. read-back validate backup
    final backupReadJson = await secure.readValue(_backupKey);
    if (backupReadJson == null ||
        !_jsonEquals(jsonDecode(backupReadJson), sourceList)) {
      return ConnectionMigrationResult(
        json: sourceJson,
        error:
            l10n?.connMigrationBackupValidationFailed ??
            'Backup validation failed. Migration was not performed to avoid data loss.',
      );
    }

    // 5. migrate records
    List<Map<String, dynamic>> migratedList;
    try {
      migratedList = sourceList
          .map((record) => _migrateRecord(record as Map<String, dynamic>))
          .toList();
    } catch (e) {
      // Migration of a record failed; rollback and return source
      final rollbackError = await _rollback(secure, sourceJson, l10n: l10n);
      if (rollbackError != null) {
        return ConnectionMigrationResult(
          json: sourceJson,
          error:
              l10n?.connMigrationRecordRollbackFailed(rollbackError) ??
              'Migration of a connection record failed and data rollback also failed. $rollbackError',
          warning:
              l10n?.connMigrationOriginalError('$e') ?? 'Original error: $e',
        );
      }
      return ConnectionMigrationResult(
        json: sourceJson,
        warning:
            l10n?.connMigrationRecordFailedPreserved('$e') ??
            'Migration of a connection record failed: $e. Original data preserved.',
      );
    }
    final migratedJson = jsonEncode(migratedList);

    // 6. write migrated primary
    try {
      await secure.writeValue(_storageKey, migratedJson);
    } catch (e) {
      final rollbackError = await _rollback(secure, sourceJson, l10n: l10n);
      if (rollbackError != null) {
        return ConnectionMigrationResult(
          json: sourceJson,
          error:
              l10n?.connMigrationWriteRollbackFailed(rollbackError) ??
              'Failed to write migrated storage and data rollback also failed. $rollbackError',
          warning:
              l10n?.connMigrationOriginalError('$e') ?? 'Original error: $e',
        );
      }
      return ConnectionMigrationResult(
        json: sourceJson,
        warning:
            l10n?.connMigrationWriteRestored('$e') ??
            'Failed to write migrated storage: $e. Original data restored.',
      );
    }

    // 7. read-back validate primary
    final primaryReadJson = await secure.readValue(_storageKey);
    var primaryValid = false;
    if (primaryReadJson != null) {
      try {
        primaryValid = _jsonEquals(jsonDecode(primaryReadJson), migratedList);
      } catch (_) {
        primaryValid = false;
      }
    }
    if (primaryReadJson == null || !primaryValid) {
      final rollbackError = await _rollback(secure, sourceJson, l10n: l10n);
      if (rollbackError != null) {
        return ConnectionMigrationResult(
          json: sourceJson,
          error:
              l10n?.connMigrationValidationRollbackFailed(rollbackError) ??
              'Migrated storage validation failed and data rollback also failed. $rollbackError',
        );
      }
      return ConnectionMigrationResult(
        json: sourceJson,
        error:
            l10n?.connMigrationValidationRestored ??
            'Migrated storage validation failed. Original data restored. Please check storage space or reinstall the app.',
      );
    }

    // 8. delete backup on success
    try {
      await secure.deleteValue(_backupKey);
    } catch (_) {
      // backup deletion failure is not critical
    }

    return ConnectionMigrationResult(json: primaryReadJson);
  }

  static bool _listNeedsMigration(List<dynamic> list) {
    for (final record in list) {
      if (record is Map<String, dynamic> &&
          !_isCurrentSchemaRecord(record) &&
          record.containsKey('tmuxPath')) {
        return true;
      }
    }
    return false;
  }

  /// [record] 是否为当前 schema（`storageSchemaVersion == current`）。
  ///
  /// 当前 schema 的记录可能含有兼容 downgrade 的 `tmuxPath`，
  /// 因此不能只靠是否存在 `tmuxPath` 来判断是否需要 migration（G6 共识#4）。
  static bool _isCurrentSchemaRecord(Map<String, dynamic> record) {
    return record.containsKey('storageSchemaVersion') &&
        record['storageSchemaVersion'] == ConnectionStorageSchema.current;
  }

  static Map<String, dynamic> _migrateRecord(Map<String, dynamic> record) {
    // 当前 schema 的记录保留兼容 downgrade 的 tmuxPath，因此不做修改。
    if (_isCurrentSchemaRecord(record)) {
      return record;
    }
    final newRecord = Map<String, dynamic>.of(record);
    final hasMultiplexer = newRecord.containsKey('multiplexer');
    if (newRecord.containsKey('tmuxPath')) {
      final tmuxPath = newRecord.remove('tmuxPath') as String?;
      if (!hasMultiplexer) {
        final executablePath = tmuxPath?.isNotEmpty == true ? tmuxPath : null;
        newRecord['multiplexer'] = MultiplexerConfig.tmux(
          executablePath,
        ).toJson();
      }
    }
    return newRecord;
  }

  /// 把 [sourceJson] 写回 primary。失败则读取 backup
  /// 恢复 primary。仍然失败则返回不含敏感信息的错误消息。
  static Future<String?> _rollback(
    SecureStorageService secure,
    String sourceJson, {
    AppLocalizations? l10n,
  }) async {
    try {
      await secure.writeValue(_storageKey, sourceJson);
      return null;
    } catch (_) {
      // 向 primary 恢复 source 失败时，尝试从 backup 恢复
      final backupJson = await secure.readValue(_backupKey);
      if (backupJson != null) {
        try {
          await secure.writeValue(_storageKey, backupJson);
          return null;
        } catch (_) {}
      }
      return l10n?.connMigrationRestoreFailed ??
          'Failed to restore connection data from backup. Please check storage space or reinstall the app.';
    }
  }

  static Future<ConnectionMigrationResult> _recoverFromBackup(
    SecureStorageService secure,
    Object cause, {
    AppLocalizations? l10n,
  }) async {
    final backupJson = await secure.readValue(_backupKey);
    if (backupJson != null) {
      try {
        final backupList = jsonDecode(backupJson) as List<dynamic>;
        if (backupList.isNotEmpty) {
          // Attempt to restore backup to primary
          try {
            await secure.writeValue(_storageKey, backupJson);
          } catch (e) {
            // Primary restore failed, but backup is still readable
            return ConnectionMigrationResult(
              json: backupJson,
              warning:
                  l10n?.connMigrationRecoverUsingBackup('$cause', '$e') ??
                  'Stored connections were invalid; using available backup. Error: $cause. Primary restore failed: $e',
            );
          }
          return ConnectionMigrationResult(
            json: backupJson,
            warning:
                l10n?.connMigrationRecoveredFromBackup('$cause') ??
                'Stored connections were invalid; restored from backup. Error: $cause',
          );
        }
      } catch (_) {
        // backup is also invalid
      }
    }
    return ConnectionMigrationResult(
      error:
          l10n?.connMigrationNoUsableBackup ??
          'Stored connections are invalid and no usable backup is available. Please re-add your connections or clear app data.',
      warning:
          l10n?.connMigrationOriginalError('$cause') ??
          'Original error: $cause',
    );
  }

  static Future<void> _deleteStaleBackup(SecureStorageService secure) async {
    try {
      final existing = await secure.readValue(_backupKey);
      if (existing != null) {
        await secure.deleteValue(_backupKey);
      }
    } catch (_) {
      // ignore
    }
  }

  static bool _jsonEquals(dynamic a, dynamic b) {
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_jsonEquals(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !_jsonEquals(a[key], b[key])) {
          return false;
        }
      }
      return true;
    }
    return a == b;
  }
}
