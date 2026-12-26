import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../background/power_policy.dart';

/// 网络连接状态
enum NetworkStatus {
  /// 网络可用
  online,

  /// 网络不可用
  offline,
}

NetworkKind classifyNetwork(List<ConnectivityResult> results) {
  if (results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet)) {
    return NetworkKind.wifi;
  }
  if (results.contains(ConnectivityResult.mobile)) return NetworkKind.mobile;
  return NetworkKind.unknown;
}

/// 监听网络状态的服务
///
/// 使用 connectivity_plus 检测网络连接与断开，
/// 作为 SSH 自动重连的触发信号。
class NetworkMonitor {
  NetworkMonitor({
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
    Stream<List<ConnectivityResult>> Function()? onConnectivityChanged,
  }) : _checkConnectivity =
           checkConnectivity ?? Connectivity().checkConnectivity,
       _onConnectivityChanged =
           onConnectivityChanged ??
           (() => Connectivity().onConnectivityChanged);

  final Future<List<ConnectivityResult>> Function() _checkConnectivity;
  final Stream<List<ConnectivityResult>> Function() _onConnectivityChanged;
  StreamSubscription<List<ConnectivityResult>>? _subscription;

  final _statusController = StreamController<NetworkStatus>.broadcast();
  final _rawController = StreamController<List<ConnectivityResult>>.broadcast();
  Set<ConnectivityResult>? _lastResults;

  final _changes =
      StreamController<({NetworkStatus status, NetworkKind kind})>.broadcast();
  NetworkKind _kind = NetworkKind.unknown;
  NetworkKind get kind => _kind;
  Stream<({NetworkStatus status, NetworkKind kind})> get changes =>
      _changes.stream;

  NetworkStatus _currentStatus = NetworkStatus.online;

  /// 当前网络状态
  NetworkStatus get currentStatus => _currentStatus;

  /// 网络状态变化流
  Stream<NetworkStatus> get statusStream => _statusController.stream;

  /// 原始连接集合每次变化都会发出。VPN 出现/消失这类"在线状态与网络类型都不变"
  /// 的变化也包括在内，重连策略用它判断路径是否可能已恢复。
  Stream<List<ConnectivityResult>> get rawChanges => _rawController.stream;

  /// 当前网络是否可用
  bool get isOnline => _currentStatus == NetworkStatus.online;

  /// 开始监听
  Future<void> start() async {
    // 获取初始网络状态
    final results = await _checkConnectivity();
    _updateStatus(results);

    // 监听后续状态变化
    _subscription = _onConnectivityChanged().listen(_updateStatus);
  }

  /// 停止监听
  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  /// 更新网络状态
  void _updateStatus(List<ConnectivityResult> results) {
    final raw = results.toSet();
    final last = _lastResults;
    if (last == null || last.length != raw.length || !last.containsAll(raw)) {
      _lastResults = raw;
      _rawController.add(results);
    }

    final newStatus = _determineStatus(results);
    final newKind = classifyNetwork(results);
    if (newKind != _kind || newStatus != _currentStatus) {
      _kind = newKind;
      _changes.add((status: newStatus, kind: newKind));
    }

    if (newStatus != _currentStatus) {
      final oldStatus = _currentStatus;
      _currentStatus = newStatus;
      _statusController.add(newStatus);

      // 检测从离线恢复到在线的变化
      if (oldStatus == NetworkStatus.offline &&
          newStatus == NetworkStatus.online) {
        // 恢复事件通过 statusStream 通知
      }
    }
  }

  /// 根据 ConnectivityResult 判定 NetworkStatus
  NetworkStatus _determineStatus(List<ConnectivityResult> results) {
    // 只要存在非 none 的连接即视为在线
    for (final result in results) {
      if (result != ConnectivityResult.none) {
        return NetworkStatus.online;
      }
    }
    return NetworkStatus.offline;
  }

  /// 释放资源
  Future<void> dispose() async {
    await stop();
    await _statusController.close();
    await _changes.close();
    await _rawController.close();
  }
}

/// 网络状态监听器的 provider
final networkMonitorProvider = Provider<NetworkMonitor>((ref) {
  final monitor = NetworkMonitor();

  // 自动开始监听
  monitor.start();

  ref.onDispose(() {
    monitor.dispose();
  });

  return monitor;
});

/// 网络状态流的 provider
final networkStatusProvider = StreamProvider<NetworkStatus>((ref) {
  final monitor = ref.watch(networkMonitorProvider);
  return monitor.statusStream;
});
