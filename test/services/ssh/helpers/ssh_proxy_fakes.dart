import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

/// SshProxyTunneler 测试用的 fake 集合（遵循 ssh_client_fakes.dart 中
/// FakeSocket / FakeRawSshClient 的 noSuchMethod 模式）。

/// 作为 `forwardLocal` 返回值的假转发通道（SSHForwardChannel 在
/// dartssh2 侧已 implements SSHSocket，无需适配器）。
class FakeForwardChannel implements SSHForwardChannel {
  FakeForwardChannel({required this.remoteHost, required this.remotePort});

  final String remoteHost;
  final int remotePort;

  final _stream = StreamController<Uint8List>();
  final _sink = StreamController<List<int>>();
  bool closed = false;

  @override
  Stream<Uint8List> get stream => _stream.stream;

  @override
  StreamSink<List<int>> get sink => _sink.sink;

  @override
  Future<void> get done => _stream.done;

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _stream.close();
    await _sink.close();
  }

  @override
  void destroy() => unawaited(close());

  @override
  Future<void> flush() async {}
}

/// hop 用的假 SSHClient。
///
/// 可在测试中控制 `authenticated` 的完成（[completeAuthentication] /
/// [failAuthentication] / 未完成）以及 `forwardLocal` 的行为
/// （返回 FakeForwardChannel / throw [forwardError] /
/// 用 [forwardNeverCompletes] 让其不完成）。
class FakeProxyHopClient implements SSHClient {
  FakeProxyHopClient();

  bool _authCompleted = false;
  Object? _authError;

  /// 记录传给 forwardLocal 的转发目标。
  final forwarded = <({String host, int port})>[];

  /// 调用 forwardLocal 时 throw 的错误（null 表示正常路径）。
  Object? forwardError;

  /// 让 forwardLocal 不完成（用于验证 MR-1 超时）。
  bool forwardNeverCompletes = false;

  bool closed = false;

  /// forwardLocal 完成的通道（最后返回的那个）。
  FakeForwardChannel? lastChannel;

  void completeAuthentication() => _authCompleted = true;

  void failAuthentication(Object error) => _authError = error;

  /// 与 dartssh2 相同，以同步挂上 listener 的方式返回结果
  /// （直接用 completeError 的话，挂 listener 之前的未处理错误会
  /// 逃到测试 zone 里）。
  @override
  Future<void> get authenticated {
    final error = _authError;
    if (error != null) {
      return Future<void>.error(error);
    }
    if (_authCompleted) {
      return Future<void>.value();
    }
    // 不完成（用于验证 MR-1 超时）
    return Completer<void>().future;
  }

  @override
  Future<SSHForwardChannel> forwardLocal(
    String remoteHost,
    int remotePort, {
    String localHost = 'localhost',
    int localPort = 0,
  }) async {
    forwarded.add((host: remoteHost, port: remotePort));
    final error = forwardError;
    if (error != null) throw error;
    if (forwardNeverCompletes) {
      return Completer<SSHForwardChannel>().future;
    }
    final channel = FakeForwardChannel(
      remoteHost: remoteHost,
      remotePort: remotePort,
    );
    lastChannel = channel;
    return channel;
  }

  @override
  void close() => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
