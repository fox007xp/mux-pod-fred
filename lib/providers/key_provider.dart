import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/keychain/secure_storage.dart';
import '../services/keychain/ssh_key_service.dart';

/// 表示密钥来源的 Enum
enum KeySource {
  generated, // 应用内生成
  imported, // 通过文件或粘贴导入
}

/// SSH 密钥元数据
class SshKeyMeta {
  final String id;
  final String name;
  final String type; // 'ed25519' | 'rsa-2048' | 'rsa-3072' | 'rsa-4096'
  final String? publicKey;
  final String? fingerprint; // SHA256 指纹
  final bool hasPassphrase;
  final DateTime createdAt;
  final String? comment;
  final KeySource source; // 密钥来源
  final bool isAvailable; // 私钥是否可解密（false 表示密钥损坏）

  const SshKeyMeta({
    required this.id,
    required this.name,
    required this.type,
    this.publicKey,
    this.fingerprint,
    this.hasPassphrase = false,
    required this.createdAt,
    this.comment,
    this.source = KeySource.generated,
    this.isAvailable = true,
  });

  SshKeyMeta copyWith({
    String? id,
    String? name,
    String? type,
    String? publicKey,
    String? fingerprint,
    bool? hasPassphrase,
    DateTime? createdAt,
    String? comment,
    KeySource? source,
    bool? isAvailable,
  }) {
    return SshKeyMeta(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      publicKey: publicKey ?? this.publicKey,
      fingerprint: fingerprint ?? this.fingerprint,
      hasPassphrase: hasPassphrase ?? this.hasPassphrase,
      createdAt: createdAt ?? this.createdAt,
      comment: comment ?? this.comment,
      source: source ?? this.source,
      isAvailable: isAvailable ?? this.isAvailable,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'type': type,
      'publicKey': publicKey,
      'fingerprint': fingerprint,
      'hasPassphrase': hasPassphrase,
      'createdAt': createdAt.toIso8601String(),
      'comment': comment,
      'source': source.name,
      'isAvailable': isAvailable,
    };
  }

  factory SshKeyMeta.fromJson(Map<String, dynamic> json) {
    return SshKeyMeta(
      id: json['id'] as String,
      name: json['name'] as String,
      type: json['type'] as String,
      publicKey: json['publicKey'] as String?,
      fingerprint: json['fingerprint'] as String?,
      hasPassphrase: json['hasPassphrase'] as bool? ?? false,
      createdAt: DateTime.parse(json['createdAt'] as String),
      comment: json['comment'] as String?,
      source: KeySource.values.firstWhere(
        (e) => e.name == (json['source'] as String?),
        orElse: () => KeySource.generated,
      ),
      isAvailable: json['isAvailable'] as bool? ?? true,
    );
  }
}

/// 密钥列表的状态
class KeysState {
  final List<SshKeyMeta> keys;
  final bool isLoading;
  final String? error;
  final List<SshKeyMeta> damagedKeys; // 损坏的密钥（用于弹窗提示）

  const KeysState({
    this.keys = const [],
    this.isLoading = false,
    this.error,
    this.damagedKeys = const [],
  });

  KeysState copyWith({
    List<SshKeyMeta>? keys,
    bool? isLoading,
    String? error,
    List<SshKeyMeta>? damagedKeys,
  }) {
    return KeysState(
      keys: keys ?? this.keys,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      damagedKeys: damagedKeys ?? this.damagedKeys,
    );
  }
}

/// 管理 SSH 密钥的 Notifier
class KeysNotifier extends Notifier<KeysState> {
  static const String _storageKey = 'ssh_keys_meta';

  bool _disposed = false;
  int _loadGeneration = 0;

  @override
  KeysState build() {
    ref.onDispose(() => _disposed = true);
    _loadKeys();
    return const KeysState(isLoading: true);
  }

  Future<void> _loadKeys() async {
    final generation = ++_loadGeneration;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || generation != _loadGeneration) return;
      final jsonString = prefs.getString(_storageKey);

      if (jsonString != null) {
        final jsonList = jsonDecode(jsonString) as List<dynamic>;
        final keys = jsonList
            .map((json) => SshKeyMeta.fromJson(json as Map<String, dynamic>))
            .toList();

        // 按创建时间排序（降序）
        keys.sort((a, b) => b.createdAt.compareTo(a.createdAt));

        // 检查私钥是否可用（检测损坏密钥）
        final storage = SecureStorageService();
        for (var i = 0; i < keys.length; i++) {
          final privateKey = await storage.getPrivateKey(keys[i].id);
          if (_disposed || generation != _loadGeneration) return;
          // 可用性不用保存值，每次加载都用读取结果覆盖
          keys[i] = keys[i].copyWith(isAvailable: privateKey != null);
        }

        final damagedKeys = keys.where((k) => !k.isAvailable).toList();
        if (_disposed || generation != _loadGeneration) return;
        state = KeysState(keys: keys, damagedKeys: damagedKeys);
      } else {
        if (_disposed || generation != _loadGeneration) return;
        state = const KeysState();
      }
    } catch (e) {
      if (!_disposed && generation == _loadGeneration) {
        state = KeysState(error: e.toString());
      }
    }
  }

  Future<void> _saveKeys() async {
    final prefs = await SharedPreferences.getInstance();
    // 按创建时间排序（降序）
    final keys = [...state.keys]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final jsonList = keys.map((k) => k.toJson()).toList();
    await prefs.setString(_storageKey, jsonEncode(jsonList));
  }

  /// 添加密钥
  Future<void> add(SshKeyMeta key) async {
    final keys = [...state.keys, key]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    state = state.copyWith(keys: keys);
    await _saveKeys();
  }

  /// 删除密钥
  Future<void> remove(String id) async {
    final keys = state.keys.where((k) => k.id != id).toList();
    state = state.copyWith(keys: keys);
    await _saveKeys();
  }

  /// 更新密钥
  Future<void> update(SshKeyMeta key) async {
    final keys = state.keys.map((k) {
      return k.id == key.id ? key : k;
    }).toList();
    state = state.copyWith(keys: keys);
    await _saveKeys();
  }

  /// 获取密钥
  SshKeyMeta? getById(String id) {
    try {
      return state.keys.firstWhere((k) => k.id == id);
    } catch (e) {
      return null;
    }
  }

  /// 重新加载
  Future<void> reload() async {
    state = state.copyWith(isLoading: true, error: null);
    await _loadKeys();
  }
}

/// 返回指定密钥 ID 是否为损坏密钥（私钥读不出来）。
bool isKeyDamaged(KeysState state, String? keyId) {
  if (keyId == null) return false;
  return state.keys.any((k) => k.id == keyId && !k.isAvailable);
}

/// SSH 密钥 Provider
final keysProvider = NotifierProvider<KeysNotifier, KeysState>(() {
  return KeysNotifier();
});

/// SSH 密钥服务 Provider
final sshKeyServiceProvider = Provider<SshKeyService>((ref) {
  return SshKeyService();
});

/// 安全存储 Provider
final secureStorageProvider = Provider<SecureStorageService>((ref) {
  return SecureStorageService();
});
