import 'dart:typed_data';

import '../backend/multiplexer_config.dart';

// inventory: SSH-003
/// SSH 连接选项
class SshConnectOptions {
  // inventory: SSH-004
  // inventory: LEGACY-0128
  /// 密码认证使用的密码
  final String? password;

  // inventory: SSH-005
  // inventory: LEGACY-0129
  /// 密钥认证使用的私钥（PEM 格式）
  final String? privateKey;

  // inventory: SSH-006
  // inventory: LEGACY-0130
  /// 私钥密码短语（passphrase）
  final String? passphrase;

  // inventory: SSH-007
  /// 多路复用器配置（为 null 时自动探测）
  final MultiplexerConfig? multiplexer;

  // inventory: SSH-008
  // inventory: LEGACY-0132
  /// 连接超时时间（秒）
  final int timeout;

  // inventory: SSH-043
  /// 自动接受未知的主机密钥（TOFU 首次信任模式）。
  /// 为 false 时，未保存过指纹的主机将被拒绝连接。
  final bool acceptNewHostKeys;

  /// 经跳板机连接的运行时配置（为 null 时直连，保持当前行为完全不变）。
  ///
  /// 仅承载从持久化结构（`ProxyConfig`）解析出凭据后的已解析结果
  /// （M3：forwardHost / forwardPort 均为已解析的非空值）。
  final SshProxyOptions? proxy;

  /// keepalive 探测超时的覆盖值（秒，null = 自动）。
  ///
  /// 承载 UI 侧按「连接单独设置 > 全局设置」解析后的结果；为 null 时由
  /// 传输层（[SshKeepAlive.resolveKeepAliveTimeoutSeconds]）按公式计算
  /// （有跳板机：10 + hop 数 × 5；无跳板机：10）（🤝3 职责分离：
  /// UI 负责配置优先级解析，传输层负责套用公式）。
  final int? keepAliveTimeoutSeconds;

  SshConnectOptions({
    this.password,
    this.privateKey,
    this.passphrase,
    this.multiplexer,
    this.timeout = 10,
    this.acceptNewHostKeys = true,
    this.proxy,
    this.keepAliveTimeoutSeconds,
  });
}

/// 运行时已完成解析的单个跳板机跳点（运行时结构）。
///
/// 承载将持久化结构（`ProxyHop`）中的 keyId 在存储中解析后的明文凭据；
/// 采用独立的运行时结构是为了不向传输层暴露存储的命名规则（M3，design-v2 §2(e)）。
/// （M3，design-v2 §2(e)）。
class SshProxyHop {
  /// 跳板机主机地址。
  final String host;

  /// 跳板机端口。
  final int port;

  /// 跳板机用户名。
  final String username;

  /// 已解析的密码（密码认证时使用）。
  final String? password;

  /// 已解析的私钥 PEM（密钥认证时使用）。
  final String? privateKey;

  /// 私钥密码短语。
  final String? passphrase;

  const SshProxyHop({
    required this.host,
    this.port = 22,
    required this.username,
    this.password,
    this.privateKey,
    this.passphrase,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SshProxyHop &&
          runtimeType == other.runtimeType &&
          host == other.host &&
          port == other.port &&
          username == other.username &&
          password == other.password &&
          privateKey == other.privateKey &&
          passphrase == other.passphrase;

  @override
  int get hashCode =>
      Object.hash(host, port, username, password, privateKey, passphrase);

  @override
  String toString() =>
      'SshProxyHop(host: $host, port: $port, '
      'username: $username)';
}

/// 运行时已解析的跳板链路（运行时结构，L2）。
///
/// [forwardHost] / [forwardPort] 是由解析器填入的已解析目标地址
/// 非 null 值（M3）。
class SshProxyOptions {
  /// 跳板机链路（按链路顺序排列，hop 0 最先发起拨号）。
  final List<SshProxyHop> hops;

  /// 最终转发目标主机（已解析，非 null）。
  final String forwardHost;

  /// 最终转发目标端口（已解析，非 null）。
  final int forwardPort;

  const SshProxyOptions({
    required this.hops,
    required this.forwardHost,
    required this.forwardPort,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SshProxyOptions &&
          runtimeType == other.runtimeType &&
          forwardHost == other.forwardHost &&
          forwardPort == other.forwardPort &&
          _hopsEqual(other);

  /// 逐元素深度比较 hops 列表。
  bool _hopsEqual(SshProxyOptions other) {
    if (hops.length != other.hops.length) return false;
    for (var i = 0; i < hops.length; i++) {
      if (hops[i] != other.hops[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(hops), forwardHost, forwardPort);

  @override
  String toString() =>
      'SshProxyOptions(hops: $hops, '
      'forwardHost: $forwardHost, forwardPort: $forwardPort)';
}

// inventory: SSH-009
/// Shell 选项
class ShellOptions {
  // inventory: SSH-010
  // inventory: LEGACY-0133
  /// 终端类型（TERM）
  final String term;

  // inventory: SSH-011
  // inventory: LEGACY-0134
  /// 列数
  final int cols;

  // inventory: SSH-012
  // inventory: LEGACY-0135
  /// 行数
  final int rows;

  const ShellOptions({
    this.term = 'xterm-256color',
    this.cols = 80,
    this.rows = 24,
  });
}

// inventory: SSH-013
/// SSH 连接事件
class SshEvents {
  // inventory: SSH-014
  // inventory: LEGACY-0136
  /// 收到数据时触发
  final void Function(Uint8List data)? onData;

  // inventory: SSH-015
  /// 连接关闭时触发
  final void Function()? onClose;

  // inventory: SSH-016
  /// 发生错误时触发
  final void Function(Object error)? onError;

  const SshEvents({this.onData, this.onClose, this.onError});

  // inventory: SSH-017
  // inventory: LEGACY-0137
  SshEvents copyWith({
    void Function(Uint8List data)? onData,
    void Function()? onClose,
    void Function(Object error)? onError,
  }) {
    return SshEvents(
      onData: onData ?? this.onData,
      onClose: onClose ?? this.onClose,
      onError: onError ?? this.onError,
    );
  }
}
