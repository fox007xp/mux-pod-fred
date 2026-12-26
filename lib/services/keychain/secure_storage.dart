import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 安全加密存储服务
class SecureStorageService {
  final FlutterSecureStorage _storage;

  /// 测试用内存存储。
  static Map<String, String>? _testValues;

  /// 测试用：读取时会抛异常（无法解密）的键名列表。
  static Set<String>? _testThrowKeys;

  /// 设置测试用的存储键值对。
  /// 传入 null 解除测试模式。
  static void setTestValues(Map<String, String>? values) {
    _testValues = values != null ? Map.of(values) : null;
  }

  /// 测试用：指定读取时抛异常（PlatformException：无法解密）的键名。
  /// 传入 null 解除设置。
  static void setTestThrowKeys(Set<String>? keys) {
    _testThrowKeys = keys != null ? Set.of(keys) : null;
  }

  SecureStorageService() : _storage = const FlutterSecureStorage();

  // ===== 密码管理 =====

  /// 保存密码
  Future<void> savePassword(String connectionId, String password) async {
    await _writeValue('password_$connectionId', password);
  }

  /// 读取密码
  Future<String?> getPassword(String connectionId) async {
    return await _readValue('password_$connectionId');
  }

  /// 删除密码
  Future<void> deletePassword(String connectionId) async {
    await _deleteValue('password_$connectionId');
  }

  // ===== 跳板机（proxy hop）密码管理 =====

  /// 保存跳板机密码（键名：proxy_password_{id}_{hopIndex}）。
  Future<void> saveProxyPassword(
    String connectionId,
    int hopIndex,
    String password,
  ) async {
    await _writeValue('proxy_password_${connectionId}_$hopIndex', password);
  }

  /// 读取跳板机密码。
  Future<String?> getProxyPassword(String connectionId, int hopIndex) async {
    return await _readValue('proxy_password_${connectionId}_$hopIndex');
  }

  /// 删除跳板机密码。
  ///
  /// 指定 [hopIndex] 时仅删除该 hop（用于 hop 缩减时的孤儿数据
  /// 定向清理）。传 null 时删除该连接关联的全部 hop（删除整个连接或
  /// 用于禁用代理）。删除全部 hop 时按连接 ID 前缀枚举并
  /// 逐个探测，因此 hop 上限调整或索引有空洞时也不会漏删残留。
  /// 若枚举失败（如部分无法解密）则放弃枚举部分继续处理
  /// （与 [deleteAllHostKeyFingerprints] 采用相同的清理策略）。
  Future<void> deleteProxyPassword(String connectionId, {int? hopIndex}) async {
    if (hopIndex != null) {
      await _deleteValue('proxy_password_${connectionId}_$hopIndex');
      return;
    }
    try {
      final keys = await getKeysWithPrefix('proxy_password_${connectionId}_');
      for (final key in keys) {
        await _deleteValue(key);
      }
    } catch (e) {
      debugPrint(
        '[SecureStorage] deleteProxyPassword enumeration failed for '
        'id=$connectionId: $e',
      );
    }
  }

  // ===== SSH鍵管理 =====

  /// 保存私钥
  Future<void> savePrivateKey(String keyId, String privateKey) async {
    await _writeValue('privatekey_$keyId', privateKey);
  }

  /// 读取私钥
  ///
  /// 无法解密（如 Keystore 密钥丢失）时捕获异常并返回 null。
  /// 其它异常（临时故障、实现缺陷）重新抛出，不误判为数据损坏。
  Future<String?> getPrivateKey(String keyId) async {
    try {
      return await _readValue('privatekey_$keyId');
    } on PlatformException catch (e) {
      // Keystore 无法解密（Failed to unwrap key）等 → 视为损坏密钥返回 null
      debugPrint(
        '[SecureStorage] getPrivateKey failed for id=$keyId: ${e.code}',
      );
      return null;
    } catch (e) {
      // 临时故障或代码缺陷异常重新抛出（不误判为数据损坏）
      debugPrint(
        '[SecureStorage] getPrivateKey unexpected error for id=$keyId: $e',
      );
      rethrow;
    }
  }

  /// 删除私钥
  Future<void> deletePrivateKey(String keyId) async {
    await _deleteValue('privatekey_$keyId');
  }

  /// 保存密码短语（passphrase）
  Future<void> savePassphrase(String keyId, String passphrase) async {
    await _writeValue('passphrase_$keyId', passphrase);
  }

  /// 读取密码短语（passphrase）
  Future<String?> getPassphrase(String keyId) async {
    return await _readValue('passphrase_$keyId');
  }

  /// 删除密码短语（passphrase）
  Future<void> deletePassphrase(String keyId) async {
    await _deleteValue('passphrase_$keyId');
  }

  // ===== 工具函数 =====

  /// 删除全部数据
  Future<void> deleteAll() async {
    if (_testValues != null) {
      _testValues!.clear();
      return;
    }
    await _storage.deleteAll();
  }

  /// 获取具有指定前缀的所有键名列表
  Future<List<String>> getKeysWithPrefix(String prefix) async {
    final all = await _readAllValues();
    return all.keys.where((key) => key.startsWith(prefix)).toList();
  }

  // ===== 底层存储 =====

  /// 读取指定任意键的值。
  Future<String?> readValue(String key) async => _readValue(key);

  /// 写入指定任意键的值。
  Future<void> writeValue(String key, String value) async =>
      _writeValue(key, value);

  /// 删除指定任意键的值。
  Future<void> deleteValue(String key) async => _deleteValue(key);

  Future<String?> _readValue(String key) async {
    if (_testValues != null) {
      if (_testThrowKeys?.contains(key) ?? false) {
        throw PlatformException(
          code: 'invalid_key',
          message: 'Failed to unwrap key',
        );
      }
      return _testValues![key];
    }
    return await _storage.read(key: key);
  }

  Future<void> _writeValue(String key, String value) async {
    if (_testValues != null) {
      _testValues![key] = value;
      return;
    }
    await _storage.write(key: key, value: value);
  }

  Future<void> _deleteValue(String key) async {
    if (_testValues != null) {
      _testValues!.remove(key);
      return;
    }
    await _storage.delete(key: key);
  }

  Future<Map<String, String>> _readAllValues() async {
    if (_testValues != null) {
      return Map.of(_testValues!);
    }
    // resetOnError 默认为 true，Android 的 readAll() 只要有一条解密
    // 若其中存在无法解密的条目，会清空整个安全存储后重试
    // （连密码、私钥和连接配置都会被一起删掉），不能用全量列举的粗暴方式，
    // 不具备该行为，因此仅在此处显式关闭以便捕获异常。
    return await _storage.readAll(
      aOptions: const AndroidOptions(resetOnError: false),
    );
  }

  // ===== 主机密钥校验 =====

  /// 保存主机密钥指纹
  Future<void> saveHostKeyFingerprint(
    String host,
    int port,
    String type,
    String fingerprint,
  ) async {
    final key = _hostKeyKey(host, port, type);
    await _writeValue(key, fingerprint);
    await _rememberHostKey(key);
  }

  /// 读取主机密钥指纹
  Future<String?> getHostKeyFingerprint(
    String host,
    int port,
    String type,
  ) async {
    return await _readValue(_hostKeyKey(host, port, type));
  }

  /// 删除主机密钥指纹
  Future<void> deleteHostKeyFingerprint(
    String host,
    int port,
    String type,
  ) async {
    final key = _hostKeyKey(host, port, type);
    await _deleteValue(key);
    await _forgetHostKey(key);
  }

  /// 删除所有已保存的主机密钥指纹并返回删除条数。
  ///
  /// 服务器主机密钥变更或本地存储损坏时，清除应用数据
  /// 无需清空全部数据即可让下次连接重新确认主机密钥。
  ///
  /// 索引中记录的键逐个删除。单独按键删除不需要解密内容，所以
  /// 即使保存的 fingerprint 损坏也能成功（本功能的本意）。
  /// 没有索引的旧版本遗留数据通过列举补上，但列举过程需要解密
  /// 因此可能失败。即使失败也继续执行索引侧删除。
  Future<int> deleteAllHostKeyFingerprints() async {
    final keys = <String>{};
    try {
      keys.addAll(await _hostKeyIndex());
    } on PlatformException catch (e) {
      debugPrint('hostkey index unreadable: ${e.code}');
    }
    try {
      keys.addAll(await getKeysWithPrefix(_hostKeyPrefix));
    } on PlatformException catch (e) {
      debugPrint('hostkey enumeration failed: ${e.code}');
    }
    keys.remove(_hostKeyIndexKey);
    for (final key in keys) {
      await _deleteValue(key);
    }
    await _deleteValue(_hostKeyIndexKey);
    return keys.length;
  }

  // ===== 主机密钥索引 =====
  //
  // 只把「写了哪个键」归并为一条记录保存。fingerprint
  // 索引与密钥正文分开存储，因此即使正文解密失败也能从索引读出键名
  // 以便逐个删除。索引键本身也带 hostkey_ 前缀，因此
  // 全部清空时一并被删除。

  Future<Set<String>> _hostKeyIndex() async {
    final raw = await _readValue(_hostKeyIndexKey);
    if (raw == null || raw.isEmpty) return <String>{};
    return raw.split('\n').where((k) => k.isNotEmpty).toSet();
  }

  Future<void> _rememberHostKey(String key) async {
    final index = await _hostKeyIndex();
    if (!index.add(key)) return;
    await _writeValue(_hostKeyIndexKey, index.join('\n'));
  }

  Future<void> _forgetHostKey(String key) async {
    final index = await _hostKeyIndex();
    if (!index.remove(key)) return;
    await _writeValue(_hostKeyIndexKey, index.join('\n'));
  }

  static const String _hostKeyPrefix = 'hostkey_';

  /// 记录已写入主机密钥的键名索引（只存键名不存值）。
  static const String _hostKeyIndexKey = '${_hostKeyPrefix}index';

  String _hostKeyKey(String host, int port, String type) {
    return '$_hostKeyPrefix${host}_${port}_$type';
  }
}
