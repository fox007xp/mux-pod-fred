/// 经由跳板机（SSH 跳板）连接的配置。
///
/// 作为连接配置持久化字段（`Connection.proxy`）落盘的存储态结构。
/// 运行时解析好凭据的运行态结构定义在 `ssh_models.dart` 中
/// 由 `SshProxyOptions` 承担（分层约定：persisted 与 runtime 分离）。
///
/// 遵循值对象约定（`MultiplexerConfig` 模式）：
/// const 构造器 / toJson / fromJson（FormatException）/ == / copyWith。
/// 未知 JSON 结构视为损坏数据，交由 `Connection.fromJson`
/// 抛 `FormatException` 拒绝解析，以便走 null 回退（M2）。
library;

/// 跳板机链允许的最大跳数。
///
/// 在 connector 的 validate 与 UI 的「添加 hop」禁用两处同时强制约束
/// （OQ-5）。由跳数上限保证最坏延迟（hops × timeout × 2）有机械上界
/// 有上界约束，从结构上防止配置爆炸（如循环跳转链）。
const int maxProxyHops = 5;

/// 单跳跳板机的配置。
class ProxyHop {
  /// 跳板机主机地址。
  final String host;

  /// 跳板机端口号。
  final int port;

  /// 跳板机的登录用户名。
  final String username;

  /// 认证方式（`'password'` | `'key'`）。
  final String authMethod;

  /// 密钥认证时要使用的已保存密钥 ID（密码认证时为 null）。
  final String? keyId;

  /// copyWith 的清空标记 sentinel。
  static const _kClearSentinel = Object();

  const ProxyHop({
    required this.host,
    this.port = 22,
    required this.username,
    this.authMethod = 'password',
    this.keyId,
  });

  /// 返回部分字段更新后的新对象副本。
  ///
  /// 向 [keyId] 传入 `null` 可清空 `keyId`。
  ProxyHop copyWith({
    String? host,
    int? port,
    String? username,
    String? authMethod,
    Object? keyId = _kClearSentinel,
  }) {
    return ProxyHop(
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      authMethod: authMethod ?? this.authMethod,
      keyId: keyId == _kClearSentinel ? this.keyId : keyId as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'host': host,
      'port': port,
      'username': username,
      'authMethod': authMethod,
      'keyId': keyId,
    };
  }

  /// 从 JSON 恢复对象。
  ///
  /// 字段类型错误时抛 [FormatException]（损坏数据防护 M2 的
  /// 因此不会漏出 TypeError）。
  factory ProxyHop.fromJson(Map<String, dynamic> json) {
    final host = json['host'];
    final port = json['port'];
    final username = json['username'];
    final authMethod = json['authMethod'];
    final keyId = json['keyId'];
    if (host is! String) {
      throw FormatException('host must be a string: $host');
    }
    if (port != null && port is! int) {
      throw FormatException('port must be an int: $port');
    }
    if (username is! String) {
      throw FormatException('username must be a string: $username');
    }
    if (authMethod != null && authMethod is! String) {
      throw FormatException('authMethod must be a string: $authMethod');
    }
    if (keyId != null && keyId is! String) {
      throw FormatException('keyId must be a string: $keyId');
    }
    return ProxyHop(
      host: host,
      port: port as int? ?? 22,
      username: username,
      authMethod: authMethod as String? ?? 'password',
      keyId: keyId as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProxyHop &&
          runtimeType == other.runtimeType &&
          host == other.host &&
          port == other.port &&
          username == other.username &&
          authMethod == other.authMethod &&
          keyId == other.keyId;

  @override
  int get hashCode => Object.hash(host, port, username, authMethod, keyId);

  @override
  String toString() =>
      'ProxyHop(host: $host, port: $port, username: $username, '
      'authMethod: $authMethod, keyId: $keyId)';
}

/// 通过跳板机连接的完整配置。
///
/// [hops] 按链顺序排列（hop 0 为最先拨号的跳板机）。hop i
/// 经由 hop i-1 到达，最后从最终 hop 连接到 [forwardHost]:[forwardPort]
/// （未指定时默认取连接目标主机端口）转发。
class ProxyConfig {
  /// 跳板机链（按连接顺序排列，至少 1 跳）。
  final List<ProxyHop> hops;

  /// 目标转发主机（null 时使用连接配置的 host）。
  final String? forwardHost;

  /// 目标转发端口（null 时使用连接配置的 port）。
  final int? forwardPort;

  /// copyWith 的清空标记 sentinel。
  static const _kClearSentinel = Object();

  const ProxyConfig({required this.hops, this.forwardHost, this.forwardPort});

  /// 返回部分字段更新后的新对象副本。
  ///
  /// 向 [forwardHost] / [forwardPort] 传入 `null` 可分别清空对应值。
  ProxyConfig copyWith({
    List<ProxyHop>? hops,
    Object? forwardHost = _kClearSentinel,
    Object? forwardPort = _kClearSentinel,
  }) {
    return ProxyConfig(
      hops: hops ?? this.hops,
      forwardHost: forwardHost == _kClearSentinel
          ? this.forwardHost
          : forwardHost as String?,
      forwardPort: forwardPort == _kClearSentinel
          ? this.forwardPort
          : forwardPort as int?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'hops': hops.map((hop) => hop.toJson()).toList(),
      'forwardHost': forwardHost,
      'forwardPort': forwardPort,
    };
  }

  /// 从 JSON 恢复对象。
  ///
  /// 字段类型错误时抛 [FormatException]（损坏数据防护 M2 的
  /// 因此不会漏出 TypeError）。
  factory ProxyConfig.fromJson(Map<String, dynamic> json) {
    final hopsJson = json['hops'];
    if (hopsJson is! List) {
      throw FormatException('hops must be a list: ${json['hops']}');
    }
    final forwardHost = json['forwardHost'];
    final forwardPort = json['forwardPort'];
    if (forwardHost != null && forwardHost is! String) {
      throw FormatException('forwardHost must be a string: $forwardHost');
    }
    if (forwardPort != null && forwardPort is! int) {
      throw FormatException('forwardPort must be an int: $forwardPort');
    }
    return ProxyConfig(
      hops: hopsJson.map((hopJson) {
        if (hopJson is! Map) {
          throw FormatException('hop must be a map: $hopJson');
        }
        return ProxyHop.fromJson(Map<String, dynamic>.from(hopJson));
      }).toList(),
      forwardHost: forwardHost as String?,
      forwardPort: forwardPort as int?,
    );
  }

  /// 包含 hops 的深度相等判断（L1）。元素按 [ProxyHop.==] 比较。
  bool hopsEqual(ProxyConfig other) {
    if (hops.length != other.hops.length) return false;
    for (var i = 0; i < hops.length; i++) {
      if (hops[i] != other.hops[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProxyConfig &&
          runtimeType == other.runtimeType &&
          hopsEqual(other) &&
          forwardHost == other.forwardHost &&
          forwardPort == other.forwardPort;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(hops), forwardHost, forwardPort);

  @override
  String toString() =>
      'ProxyConfig(hops: $hops, forwardHost: $forwardHost, '
      'forwardPort: $forwardPort)';
}
