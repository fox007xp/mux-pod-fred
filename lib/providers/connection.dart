import '../services/backend/backend_type.dart';
import '../services/backend/multiplexer_config.dart';
import '../services/connection/connection_storage_schema.dart';
import '../services/connection/proxy_config.dart';

/// 连接配置
class Connection {
  /// 当前持久化 schema 版本（本应用写入的新格式）。
  ///
  /// 旧 JSON（无 schemaVersion、tmuxPath 格式）按 [legacyStorageSchemaVersion]
  /// 读取。让新旧 JSON 共存，降级时旧应用
  /// 也能读到，tmux backend 额外写出旧的 `tmuxPath` 字段
  /// （G6 约定#4：用 schema 号让新旧共存）。
  ///
  /// 实际值要与 service 层（[ConnectionMigration]）共享，
  /// 因此集中在 [ConnectionStorageSchema]。从 provider 层 import 会
  /// 造成循环依赖，所以通过这个别名引用。
  static const int currentStorageSchemaVersion =
      ConnectionStorageSchema.current;

  /// 旧 JSON（无 schemaVersion、tmuxPath 格式）的版本。
  static const int legacyStorageSchemaVersion = ConnectionStorageSchema.legacy;

  final String id;
  final String name;
  final String host;
  final int port;
  final String username;
  final String authMethod; // 'password' | 'key'
  final String? keyId;

  /// 使用的 multiplexer 配置。
  final MultiplexerConfig multiplexer;

  /// 持久化 schema 版本（表示 JSON 中的格式）。
  final int storageSchemaVersion;

  final DateTime createdAt;
  final DateTime? lastConnectedAt;

  /// 深链接用的标识符（可与外部脚本共享）
  final String? deepLinkId;

  /// 经跳板机连接的配置（null 表示直连）。
  final ProxyConfig? proxy;

  /// keepalive 探测超时秒数（null = 未设置、自动）。
  ///
  /// null 时按 全局设置（SharedPreferences）→ 自动公式
  /// （10 秒 + proxy hops × 5 秒 / 直连 10 秒）的顺序解析。
  final int? keepAliveTimeoutSeconds;

  Connection({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    required this.username,
    this.authMethod = 'password',
    this.keyId,
    MultiplexerConfig? multiplexer,
    int? storageSchemaVersion,
    required this.createdAt,
    this.lastConnectedAt,
    this.deepLinkId,
    this.proxy,
    this.keepAliveTimeoutSeconds,
  }) : storageSchemaVersion =
           storageSchemaVersion ?? currentStorageSchemaVersion,
       multiplexer = multiplexer ?? const MultiplexerConfig.tmux();

  Connection copyWith({
    String? id,
    String? name,
    String? host,
    int? port,
    String? username,
    String? authMethod,
    String? keyId,
    MultiplexerConfig? multiplexer,
    int? storageSchemaVersion,
    DateTime? createdAt,
    DateTime? lastConnectedAt,
    String? deepLinkId,
    bool clearDeepLinkId = false,
    ProxyConfig? proxy,
    int? keepAliveTimeoutSeconds,
    bool clearProxy = false,
    bool clearKeepAliveTimeout = false,
  }) {
    return Connection(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      authMethod: authMethod ?? this.authMethod,
      keyId: keyId ?? this.keyId,
      multiplexer: multiplexer ?? this.multiplexer,
      storageSchemaVersion: storageSchemaVersion ?? this.storageSchemaVersion,
      createdAt: createdAt ?? this.createdAt,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      deepLinkId: clearDeepLinkId ? null : (deepLinkId ?? this.deepLinkId),
      proxy: clearProxy ? null : (proxy ?? this.proxy),
      keepAliveTimeoutSeconds: clearKeepAliveTimeout
          ? null
          : (keepAliveTimeoutSeconds ?? this.keepAliveTimeoutSeconds),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'host': host,
      'port': port,
      'username': username,
      'authMethod': authMethod,
      'keyId': keyId,
      'multiplexer': multiplexer.toJson(),
      // 降级兼容：给旧应用（只读 tmuxPath）也写出 tmux 的
      // 可执行文件路径。自动探测（null）时旧应用自己会
      // 自动探测，可以省略（G6 约定#4）。
      if (multiplexer.backend == BackendType.tmux &&
          multiplexer.executablePath != null)
        'tmuxPath': multiplexer.executablePath,
      'storageSchemaVersion': currentStorageSchemaVersion,
      'createdAt': createdAt.toIso8601String(),
      'lastConnectedAt': lastConnectedAt?.toIso8601String(),
      'deepLinkId': deepLinkId,
      // optional 新增字段（保持 schema v2、仅非 null 时写入）。
      // 旧应用会忽略未知键照常读取（OQ-1：不 bump 的依据）。
      if (proxy != null) 'proxy': proxy!.toJson(),
      if (keepAliveTimeoutSeconds != null)
        'keepAliveTimeoutSeconds': keepAliveTimeoutSeconds,
    };
  }

  factory Connection.fromJson(Map<String, dynamic> json) {
    final multiplexerJson = json['multiplexer'] as Map<String, dynamic>?;
    final tmuxPath = json['tmuxPath'] as String?;
    final MultiplexerConfig multiplexer;
    if (multiplexerJson != null) {
      multiplexer = MultiplexerConfig.fromJson(multiplexerJson);
    } else if (tmuxPath != null && tmuxPath.isNotEmpty) {
      multiplexer = MultiplexerConfig.tmux(tmuxPath);
    } else {
      multiplexer = const MultiplexerConfig.tmux();
    }

    return Connection(
      id: json['id'] as String,
      name: json['name'] as String,
      host: json['host'] as String,
      port: json['port'] as int? ?? 22,
      username: json['username'] as String,
      authMethod: json['authMethod'] as String? ?? 'password',
      keyId: json['keyId'] as String?,
      multiplexer: multiplexer,
      // 无 schemaVersion 的旧 JSON 按 v1 处理。
      storageSchemaVersion:
          json['storageSchemaVersion'] as int? ?? legacyStorageSchemaVersion,
      createdAt: DateTime.parse(json['createdAt'] as String),
      lastConnectedAt: json['lastConnectedAt'] != null
          ? DateTime.parse(json['lastConnectedAt'] as String)
          : null,
      deepLinkId: json['deepLinkId'] as String?,
      proxy: _parseProxy(json['proxy']),
      keepAliveTimeoutSeconds: json['keepAliveTimeoutSeconds'] as int?,
    );
  }

  /// 解析 proxy JSON（损坏数据容错 M2）。
  ///
  /// proxy 是 optional 字段，损坏时不把整条记录
  /// 丢进 corruptedRecords，而是回退为 `null`，
  /// 记录仍留在列表里（避免终端访问中断）。
  static ProxyConfig? _parseProxy(Object? proxyJson) {
    if (proxyJson == null) return null;
    if (proxyJson is! Map) return null;
    try {
      return ProxyConfig.fromJson(Map<String, dynamic>.from(proxyJson));
    } on FormatException {
      return null;
    }
  }
}

/// 读取失败的损坏记录信息。
class CorruptedConnection {
  /// 读到的 ID（也可能没有）。
  final String? id;

  /// 损坏原因（非机密）。
  final String reason;

  /// 原始 JSON 记录（调试与恢复用）。
  final Map<String, dynamic>? rawJson;

  const CorruptedConnection({this.id, required this.reason, this.rawJson});

  Map<String, dynamic> toJson() {
    return {'id': id, 'reason': reason, 'rawJson': rawJson};
  }
}
