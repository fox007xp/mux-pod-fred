import 'dart:async';

import 'ssh_connection_state.dart';

/// 连接状态的单一持有者。
///
/// 持有 state / lastError / connectionStateStream，仅负责状态迁移
/// （connecting / connected / error / disconnected）与流事件发布。
///
/// 发布语义与原 HEAD 的 `SshClient` 完全一致：
/// - [setState]：只赋值不发流事件（用于 connect() 的 connecting/connected、
/// shell 结束的 disconnected 等原 HEAD 直接 `_state = ...` 的位置）。
/// - [transition]：仅在状态发生变化时向流中发送（对应原 HEAD 的 `_updateState`）。
/// - [emit]：无条件把当前状态发送到流中（对应原 HEAD connect() 中的强制通知位置）。
///   `_connectionStateController.add(_state)` 相当）。
class SshConnectionStateController {
  SshConnectionState _state = SshConnectionState.disconnected;
  final StreamController<SshConnectionState> _controller =
      StreamController<SshConnectionState>.broadcast();

  /// 当前连接状态。
  SshConnectionState get state => _state;

  /// 最近一次错误消息（由外观层接线的回调负责写入）。
  String? lastError;

  /// 连接状态流（供外部监听）。
  Stream<SshConnectionState> get connectionStateStream => _controller.stream;

  /// 只设置状态，不发送流事件。
  void setState(SshConnectionState newState) {
    _state = newState;
  }

  /// 仅在状态变化时发送流事件。
  void transition(SshConnectionState newState) {
    if (_state != newState) {
      _state = newState;
      _controller.add(newState);
    }
  }

  /// 无条件将当前状态发送到流中。
  void emit() {
    _controller.add(_state);
  }

  /// 关闭状态流（dispose 时调用）。
  Future<void> close() => _controller.close();
}
