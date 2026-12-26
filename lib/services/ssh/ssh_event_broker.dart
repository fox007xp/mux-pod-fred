import 'dart:typed_data';

import 'ssh_models.dart';

/// 事件分发的唯一持有者。
///
/// 持有 [SshEvents]，只负责触发 setEventHandlers / updateEventHandlers / onData /
/// onClose / onError。触发的实际动作（状态迁移和写入 lastError）
/// 由调用方（facade 的接线闭包）承担。
class SshEventBroker {
  SshEvents _events = const SshEvents();

  /// 设置事件回调。
  void setEventHandlers(SshEvents events) {
    _events = events;
  }

  /// 更新事件回调。
  void updateEventHandlers({
    void Function(Uint8List data)? onData,
    void Function()? onClose,
    void Function(Object error)? onError,
  }) {
    _events = _events.copyWith(
      onData: onData,
      onClose: onClose,
      onError: onError,
    );
  }

  /// 分发数据接收。
  void onData(Uint8List data) {
    _events.onData?.call(data);
  }

  /// 分发连接关闭。
  void onClose() {
    _events.onClose?.call();
  }

  /// 分发错误。
  void onError(Object error) {
    _events.onError?.call(error);
  }
}
