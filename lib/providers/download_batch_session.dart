import 'dart:async';

import '../services/download/download_destination.dart';
import '../services/sftp/transfer_progress.dart';
import '../services/ssh/ssh_client.dart';
import 'download_state.dart';

/// 集中管理批次世代、取消令牌、条目列表、预留文件名集合与保存目标资源的
/// 持有与释放。
///
/// 不变式（防止历史 bug M1/M2/M4 与评审 HIGH#1 复发）集中定义于此：
/// - 带世代守卫的 items 更新（[updateItem]）：旧批次未完成的回调
///   不会写入新批次的 items。
/// - 保存目标只释放一次、防止跨批次误释放（[disposeDestination]）：
///   通过已释放批次集合（[_disposedBatches]）与「仅当前世代且同一对象
///   才清空字段」两条规则，防止重复释放和误释放。
/// - 预留文件名集合（[reservedNames]）：批次内已分配的目标文件名。冲突处理的
///   调用方（[DownloadCollisionResolver]）不持有状态，从这里通过参数接收。
class DownloadBatchSession {
  DownloadBatchSession({this.onItemsPublished});

  /// items 发布（publish）时调用的回调（供 shell 将变更
  /// 同步到 [DownloadState] 的观测点）。
  final void Function(List<DownloadItemState> items)? onItemsPublished;

  /// 批次失效计数器。startDownloads 开启新批次，reset() 使其失效，
  /// 让旧批次未完成的回调（进度、完成、队列收尾）安全中止
  /// （评审 HIGH#1：防止传输中 reset 引发 RangeError/TypeError）。
  int _generation = 0;

  TransferCancelToken? _token;
  StreamSubscription<SshConnectionState>? _connectionSub;
  List<DownloadItemState> _items = [];

  /// 批次内已分配（已预留）的目标文件名集合（LOW#3），所有者为本会话。
  final Set<String> _reservedNames = {};

  /// 当前批次的保存目标（由 startDownloads/startSingleTmpDownload 设置，队列结束时
  /// 负责释放）。
  DownloadDestination? _destination;

  /// 按批次（世代）记录的目标已释放标志。
  ///
  /// 防止队列 finally 与 reset() 重复释放。按「世代」而非字段（[_destination]）
  /// 管理，可避免旧批次的 finally 误释放新批次的保存目标（替换后的
  /// 字段）（M1：从结构上杜绝跨批次误释放）。
  final Set<int> _disposedBatches = {};

  /// 当前世代号。
  int get generation => _generation;

  /// 当前批次的取消令牌（批次开始前为 null）。
  TransferCancelToken? get token => _token;

  /// 当前批次的条目列表。
  List<DownloadItemState> get items => _items;

  /// 批次内已预留的目标文件名集合（调用方只能读取和追加）。
  Set<String> get reservedNames => _reservedNames;

  /// 当前批次的保存目标。
  DownloadDestination? get destination => _destination;

  /// 开始一个新批次。
  ///
  /// 开头必定新建 [TransferCancelToken]（防止取消一次后下一批次立即被
  /// 取消的重入 bug）。通过世代不匹配使旧批次未完成的回调失效。
  void begin() {
    _generation++;
    _token = TransferCancelToken();
    _reservedNames.clear();
  }

  /// 使批次失效并恢复到接近空闲的状态（供 reset() 使用）。
  ///
  /// 取消令牌（立即中断进行中的下载，部分文件清理由服务层负责）、解除断连订阅、
  /// 废弃令牌（下次 begin 新建）、清空 items、清空保存目标引用。
  /// 保存目标资源本身的释放由 [disposeDestination] 负责（由调用方显式传入旧批次
  /// 的世代与目标快照后调用）。
  void invalidate() {
    _generation++;
    _token?.cancel();
    _connectionSub?.cancel();
    _connectionSub = null;
    _token = null;
    _items = [];
    _destination = null;
    _reservedNames.clear();
  }

  /// [batch] 是否为当前批次（世代号一致）。
  bool isCurrent(int batch) => batch == _generation;

  /// [batch] 的保存目标是否已释放。
  bool isDisposed(int batch) => _disposedBatches.contains(batch);

  /// 替换条目列表（批次开始时或冲突决策应用后确定新列表）。
  void setItems(List<DownloadItemState> items) {
    _items = items;
  }

  /// 设置保存目标（批次开始时）。
  void setDestination(DownloadDestination destination) {
    _destination = destination;
  }

  /// 注册断连监听订阅（队列执行时）。
  void setConnectionSub(StreamSubscription<SshConnectionState> sub) {
    _connectionSub = sub;
  }

  /// 只解除自己注册的订阅（防止旧批次的 finally 动到新批次的订阅）。
  void clearConnectionSub(StreamSubscription<SshConnectionState> sub) {
    if (identical(_connectionSub, sub)) _connectionSub = null;
  }

  /// 解除断连监听订阅（reset 或 provider dispose 时）。
  void cancelConnectionSub() {
    _connectionSub?.cancel();
  }

  /// 更新单个条目（带世代守卫）。
  ///
  /// [batch] 与当前世代不一致时不做任何事并返回 false
  /// （不写入 reset 后的旧批次 · HIGH#1）。[publish] 为 true 时
  /// 触发 [onItemsPublished]（由 shell 同步到 [DownloadState.items]）。
  bool updateItem(
    int index,
    DownloadItemState Function(DownloadItemState) change, {
    required bool publish,
    required int batch,
  }) {
    if (batch != _generation) return false; // 不写入旧批次（reset 后）（HIGH#1）。
    final items = List<DownloadItemState>.of(_items);
    items[index] = change(items[index]);
    _items = items;
    if (publish) {
      onItemsPublished?.call(items);
    }
    return true;
  }

  /// 释放保存目标资源（按批次粒度只释放一次，防跨批次误释放 M1）。
  ///
  /// 队列执行方（[DownloadQueueRunner]）显式传入自己持有的快照
  /// （batch + destination）调用。reset()、错误 return 等则省略批次与目标参数，
  /// 作用于当前字段（默认当前世代）。
  ///
  /// - 同一批次（世代）的重复 dispose 由 [_disposedBatches] 抑制（兼容队列 finally 与
  ///   reset() 同时发生的情况）。
  /// - 字段（[_destination]）只在「当前世代且同一对象」时才清空，
  ///   因此旧批次的 finally 不会把新批次的字段（已替换的目标）
  ///   置为 null。
  /// - 失败尽力处理（静默忽略）。
  Future<void> disposeDestination({
    int? batch,
    DownloadDestination? destination,
  }) async {
    final b = batch ?? _generation;
    if (_disposedBatches.contains(b)) return; // 该批次已释放过。
    final target = destination ?? _destination;
    if (target == null) return;
    _disposedBatches.add(b);
    try {
      await target.dispose();
    } catch (_) {
      // scope 释放失败按尽力处理（不影响传输结果）。
    }
    if (b == _generation && identical(_destination, target)) {
      _destination = null;
    }
  }

  /// 释放未被批次采用的目标（如重入守卫拦截时）（尽力处理）。
  Future<void> disposeOrphan(DownloadDestination destination) async {
    try {
      await destination.dispose();
    } catch (_) {
      // 未采用目标的释放失败静默忽略（不影响传输结果）。
    }
  }

  /// 保存目标中是否存在 [name] 文件（尽力处理，失败按 false 处理）。
  ///
  /// 存在性检查失败（如 iOS scope 未开启）视为「无冲突」，让实际 `open()`
  /// 失败在对应条目上体现出来。
  Future<bool> existsInDestination(String name) async {
    final destination = _destination;
    if (destination == null) return false;
    try {
      return await destination.exists(name);
    } catch (_) {
      return false;
    }
  }
}
