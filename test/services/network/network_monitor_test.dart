import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/network/network_monitor.dart';

void main() {
  test('VPN 出现/消失（在线状态与网络类型都不变）也会发出 rawChanges', () async {
    final controller = StreamController<List<ConnectivityResult>>();
    final monitor = NetworkMonitor(
      checkConnectivity: () async => [ConnectivityResult.wifi],
      onConnectivityChanged: () => controller.stream,
    );
    final events = <List<ConnectivityResult>>[];
    monitor.rawChanges.listen(events.add);

    await monitor.start();
    await pumpEventQueue();
    expect(events, hasLength(1));

    controller.add([ConnectivityResult.wifi, ConnectivityResult.vpn]);
    await pumpEventQueue();
    expect(events, hasLength(2));

    controller.add([ConnectivityResult.wifi]);
    await pumpEventQueue();
    expect(events, hasLength(3));

    await monitor.dispose();
    await controller.close();
  });
}
