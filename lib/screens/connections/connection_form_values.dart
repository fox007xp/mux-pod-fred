import 'package:flutter/widgets.dart';

import '../../services/backend/backend_type.dart';
import '../../services/backend/multiplexer_config.dart';
import '../../services/connection/proxy_config.dart';

/// 单连接 keepalive 探测超时下限（秒，🤝3）。
const int minKeepaliveSeconds = 5;

/// 单连接 keepalive 探测超时上限（秒，🤝3）。
const int maxKeepaliveSeconds = 300;

/// 表单 hop 行的原始输入（未归一化）。
///
/// [ConnectionFormValues] 不感知 controller，由界面层
/// 从各 controller 收集为该结构后传入。
class ProxyHopInput {
  const ProxyHopInput({
    required this.hostText,
    required this.portText,
    required this.usernameText,
    required this.authMethod,
    required this.passwordText,
    this.keyId,
  });

  /// 主机输入字符串。
  final String hostText;

  /// 端口输入字符串（留空时由 [buildProxy] 取 22）。
  final String portText;

  /// 用户名输入字符串。
  final String usernameText;

  /// 认证方式（`'password'` | `'key'`）。
  final String authMethod;

  /// 密码输入字符串（留空 = 保留原值，保存时不覆写）。
  final String passwordText;

  /// 密钥认证时选中的密钥 ID。
  final String? keyId;
}

/// 表单输入值的不可变聚合对象。
///
/// 连接测试与保存共用同一套读取规则（如去空白），
/// 因此将从控制器收集输入的逻辑集中在此处，不依赖 Riverpod。
class ConnectionFormValues {
  const ConnectionFormValues({
    required this.name,
    required this.host,
    required this.portText,
    required this.username,
    required this.password,
    required this.multiplexerPath,
    required this.deepLinkId,
    required this.authMethod,
    required this.proxyEnabled,
    required this.proxyHops,
    required this.forwardHostText,
    required this.forwardPortText,
    required this.keepaliveText,
    this.keyId,
    required this.backend,
  });

  final String name;
  final String host;

  /// 端口号输入字符串（校验后解析）。
  final String portText;
  final String username;
  final String password;
  final String multiplexerPath;
  final String deepLinkId;
  final String authMethod; // 'password' | 'key'
  final String? keyId;
  final BackendType backend;

  /// 是否经过跳板机（jump host）开关状态。
  final bool proxyEnabled;

  /// 所有 hop 行的原始输入（按链路顺序）。
  final List<ProxyHopInput> proxyHops;

  /// 转发目标主机输入字符串（可选）。
  final String forwardHostText;

  /// 转发目标端口输入字符串（可选）。
  final String forwardPortText;

  /// 单连接 keepalive 输入字符串（留空 = 未设置，自动）。
  final String keepaliveText;

  /// 端口号（未输入或非法时为 22）。
  int get port => int.tryParse(portText) ?? 22;

  /// 去除首尾空白后的 multiplexer 路径（为空则返回 null）。
  String? get executablePath {
    final path = multiplexerPath.trim();
    return path.isEmpty ? null : path;
  }

  /// 去除首尾空白后的 deep link ID（为空则返回 null）。
  String? get deepLinkIdOrNull {
    final id = deepLinkId.trim();
    return id.isEmpty ? null : id;
  }

  /// 汇总所有 hop 行构建 [ProxyConfig]（🤝2 多跳）。
  ///
  /// - [proxyEnabled] 为 false 或有效行数为 0 时返回 null（直连）。
  /// - 空串归一化（M6）：转发目标主机为空串视为未指定。
  ///   未指定目标主机时忽略仅填了目标端口的输入
  ///   （没有目标主机的端口无意义）。
  ProxyConfig? buildProxy() {
    if (!proxyEnabled) return null;
    final hops = <ProxyHop>[];
    for (final hop in proxyHops) {
      final host = hop.hostText.trim();
      if (host.isEmpty) continue;
      hops.add(
        ProxyHop(
          host: host,
          port: int.tryParse(hop.portText.trim()) ?? 22,
          username: hop.usernameText.trim(),
          authMethod: hop.authMethod,
          keyId: hop.authMethod == 'key' ? hop.keyId : null,
        ),
      );
    }
    if (hops.isEmpty) return null;
    final forwardHost = forwardHostText.trim();
    final forwardPort = forwardHost.isEmpty
        ? null
        : int.tryParse(forwardPortText.trim());
    return ProxyConfig(
      hops: hops,
      forwardHost: forwardHost.isEmpty ? null : forwardHost,
      forwardPort: forwardPort,
    );
  }

  /// 将单连接 keepalive 输入解析为可空 int（🤝3）。
  ///
  /// 留空 = 未设置（null，自动）。超出范围（小于 [minKeepaliveSeconds] 或
  /// 大于 [maxKeepaliveSeconds]）或非数字时返回 null（表单校验会
  /// 阻止保存，此处防御性按未设置处理）。
  int? get keepAliveTimeoutSecondsOrNull {
    final text = keepaliveText.trim();
    if (text.isEmpty) return null;
    final value = int.tryParse(text);
    if (value == null) return null;
    if (value < minKeepaliveSeconds || value > maxKeepaliveSeconds) {
      return null;
    }
    return value;
  }

  /// 根据所选 [BackendType] 构建 [MultiplexerConfig]。
  MultiplexerConfig buildMultiplexer() {
    return backend == BackendType.herdr
        ? MultiplexerConfig(
            backend: BackendType.herdr,
            executablePath: executablePath,
          )
        : MultiplexerConfig.tmux(executablePath);
  }

  /// 从表单的各控制器收集输入值。
  factory ConnectionFormValues.fromControllers({
    required TextEditingController nameController,
    required TextEditingController hostController,
    required TextEditingController portController,
    required TextEditingController usernameController,
    required TextEditingController passwordController,
    required TextEditingController multiplexerPathController,
    required TextEditingController deepLinkIdController,
    required String authMethod,
    required String? keyId,
    required BackendType backend,
    bool proxyEnabled = false,
    List<ProxyHopInput> proxyHops = const [],
    String forwardHostText = '',
    String forwardPortText = '',
    String keepaliveText = '',
  }) {
    return ConnectionFormValues(
      name: nameController.text.trim(),
      host: hostController.text.trim(),
      portText: portController.text,
      username: usernameController.text.trim(),
      password: passwordController.text,
      multiplexerPath: multiplexerPathController.text,
      deepLinkId: deepLinkIdController.text,
      authMethod: authMethod,
      keyId: keyId,
      backend: backend,
      proxyEnabled: proxyEnabled,
      proxyHops: proxyHops,
      forwardHostText: forwardHostText,
      forwardPortText: forwardPortText,
      keepaliveText: keepaliveText,
    );
  }
}
