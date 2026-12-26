import 'dart:developer' as developer;

import '../../providers/connection_provider.dart';
import '../../services/connection/proxy_config.dart' show ProxyConfig;
import '../../services/keychain/secure_storage.dart';
import 'connection_form_values.dart';

/// 连接配置持久化（密码保存、[Connection] 对象构造、新增与更新）。
///
/// 不依赖 Riverpod。[ConnectionsNotifier] 由调用方（State）
/// 通过 `ref.read(connectionsProvider.notifier)` 获取并注入。
class ConnectionSaver {
  const ConnectionSaver();

  Future<void> save({
    required String connectionId,
    required bool isEditing,
    required ConnectionFormValues values,
    required ConnectionsNotifier notifier,
  }) async {
    if (values.authMethod == 'password' && values.password.isNotEmpty) {
      developer.log(
        'Saving password to secure storage...',
        name: 'ConnectionForm',
      );
      final storage = SecureStorageService();
      await storage.savePassword(connectionId, values.password);
      developer.log('Password saved successfully', name: 'ConnectionForm');
    }

    final proxy = values.buildProxy();
    await _syncProxyCredentials(
      connectionId: connectionId,
      isEditing: isEditing,
      proxy: proxy,
      values: values,
      notifier: notifier,
    );

    final connection = Connection(
      id: connectionId,
      name: values.name,
      host: values.host,
      port: values.port,
      username: values.username,
      authMethod: values.authMethod,
      keyId: values.authMethod == 'key' ? values.keyId : null,
      multiplexer: values.buildMultiplexer(),
      proxy: proxy,
      keepAliveTimeoutSeconds: values.keepAliveTimeoutSecondsOrNull,
      deepLinkId: values.deepLinkIdOrNull,
      createdAt: isEditing
          ? notifier.getById(connectionId)?.createdAt ?? DateTime.now()
          : DateTime.now(),
    );
    developer.log(
      'Connection object created: ${connection.name}',
      name: 'ConnectionForm',
    );

    if (isEditing) {
      developer.log('Updating existing connection...', name: 'ConnectionForm');
      await notifier.update(connection);
      developer.log('Connection updated successfully', name: 'ConnectionForm');
    } else {
      developer.log('Adding new connection...', name: 'ConnectionForm');
      await notifier.add(connection);
      developer.log('Connection added successfully', name: 'ConnectionForm');
    }
  }

  /// 跳板机凭据的写入与清理（MR-4，处理孤儿凭据问题 🤝2）。
  ///
  /// - 禁用代理后保存 → 删除所有 hop 键。
  /// - hop 数减少后保存 → 删除减少部分的索引（清理孤儿数据）。
  /// - hop 切换为密钥认证 → 删除该 hop 的密码键。
  /// - 编辑时密码留空 → 保留原值（不删除、不覆盖）。
  Future<void> _syncProxyCredentials({
    required String connectionId,
    required bool isEditing,
    required ProxyConfig? proxy,
    required ConnectionFormValues values,
    required ConnectionsNotifier notifier,
  }) async {
    final storage = SecureStorageService();
    if (proxy == null) {
      if (isEditing) {
        await storage.deleteProxyPassword(connectionId);
      }
      return;
    }

    // 编辑前的原配置（作为孤儿清理与切换清理的对照基准）。
    final previous = isEditing ? notifier.getById(connectionId) : null;
    final previousProxy = previous?.proxy;
    final previousHops = previousProxy?.hops;
    final inputHops = values.proxyHops;

    for (var i = 0; i < proxy.hops.length; i++) {
      final hop = proxy.hops[i];
      if (hop.authMethod == 'password') {
        final password = i < inputHops.length ? inputHops[i].passwordText : '';
        if (password.isNotEmpty) {
          await storage.saveProxyPassword(connectionId, i, password);
        }
        // 留空 = 保留原有值（不删除）。
      } else {
        // 切换为密钥认证 → 清理旧密码键。
        final previousWasPassword =
            previousHops != null &&
            i < previousHops.length &&
            previousHops[i].authMethod == 'password';
        if (previousWasPassword) {
          await storage.deleteProxyPassword(connectionId, hopIndex: i);
        }
      }
    }

    // hop 缩减后的孤儿数据清理（🤝2）。
    final previousHopCount = previousHops?.length ?? 0;
    for (var i = proxy.hops.length; i < previousHopCount; i++) {
      await storage.deleteProxyPassword(connectionId, hopIndex: i);
    }
  }
}
