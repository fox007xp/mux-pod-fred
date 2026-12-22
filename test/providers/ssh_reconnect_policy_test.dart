import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/ssh_reconnect_policy.dart';
import 'package:flutter_muxpod/providers/ssh_state.dart';
import 'package:flutter_muxpod/services/network/network_monitor.dart';
import 'package:flutter_muxpod/services/ssh/ssh_connection_state.dart';

void main() {
  late SshState state;
  late int reconnectCalls;
  late SshReconnectPolicy policy;
  late StreamController<NetworkStatus> status;
  late StreamController<void> anyChange;

  setUp(() {
    state = const SshState();
    reconnectCalls = 0;
    status = StreamController<NetworkStatus>.broadcast();
    anyChange = StreamController<void>.broadcast();
    policy = SshReconnectPolicy(
      reconnectAction: () async {
        reconnectCalls++;
        return false;
      },
      hasLastConnection: () => true,
      getState: () => state,
      updateState: (transform) => state = transform(state),
    );
    policy.startNetworkMonitoring(status.stream, anyChange: anyChange.stream);
  });

  tearDown(() async {
    policy.stop();
    await status.close();
    await anyChange.close();
  });

  test('在线时网络发生变化（VPN 切换）→ 重连中立即重试并重置退避', () async {
    state = const SshState(isReconnecting: true, reconnectAttempt: 6);

    anyChange.add(null);
    await pumpEventQueue();

    expect(reconnectCalls, 1);
    expect(state.reconnectAttempt, 0);
  });

  test('未在重连中 → 网络变化不触发重连', () async {
    anyChange.add(null);
    await pumpEventQueue();

    expect(reconnectCalls, 0);
  });

  test('离线 → 网络变化不触发重连', () async {
    state = const SshState(isReconnecting: true, isNetworkAvailable: false);

    anyChange.add(null);
    await pumpEventQueue();

    expect(reconnectCalls, 0);
  });

  test('离线→在线时立即重连（现有行为不回归）', () async {
    state = const SshState(
      isReconnecting: true,
      isPaused: true,
      isNetworkAvailable: false,
    );

    status.add(NetworkStatus.online);
    await pumpEventQueue();

    expect(reconnectCalls, 1);
  });

  test('回到前台且已断开 → 立即重连并重置退避', () async {
    state = const SshState(isReconnecting: true, reconnectAttempt: 8);

    policy.onAppResumed();
    await pumpEventQueue();

    expect(reconnectCalls, 1);
    expect(state.reconnectAttempt, 0);
  });

  test('回到前台且已连接 → 不重连', () async {
    state = const SshState(connectionState: SshConnectionState.connected);

    policy.onAppResumed();
    await pumpEventQueue();

    expect(reconnectCalls, 0);
  });

  test('回到前台且正在建立连接 → 不介入', () async {
    state = const SshState(connectionState: SshConnectionState.connecting);

    policy.onAppResumed();
    await pumpEventQueue();

    expect(reconnectCalls, 0);
  });

  test('手动重连立即执行并标记为重连中', () async {
    state = const SshState(connectionState: SshConnectionState.error);

    await policy.reconnectNow();

    expect(reconnectCalls, 1);
    expect(state.isReconnecting, isTrue);
  });

  test('退避上限为 30 秒', () {
    state = const SshState(reconnectAttempt: 20);

    unawaited(policy.reconnect());

    expect(state.reconnectDelayMs, 30000);
  });
}
