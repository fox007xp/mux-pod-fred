import 'dart:io';

import '../services/sftp/overwrite_choice.dart';
import 'download_state.dart';

/// 应用决定后的结果（cancel 表示中断整批）。
class CollisionResolveResult {
  const CollisionResolveResult({required this.items, required this.cancelled});

  /// 应用决定后的条目列表（cancel 时为空）。
  final List<DownloadItemState> items;

  /// 覆盖确认时是否选择了「取消」（中断整批）。
  final bool cancelled;
}

/// 负责同名冲突的预扫描、`_1` 编号、覆盖/重命名/跳过决定的名称解析。
///
/// **不把已占用名称集合作为状态保存**（所有者是 [DownloadBatchSession]）。调用方
/// 通过参数传入 [DownloadBatchSession.reservedNames]。名称解析是纯函数，
/// 不触碰 state / 通知 / 保存目标的释放（流程控制由 shell 负责）。
class DownloadCollisionResolver {
  const DownloadCollisionResolver();

  /// 预扫描保存目标中已存在同名文件的条目（传输开始前一次性确认、
  /// 避免传输过程中弹对话框）。存在性检查失败（如 iOS scope 未启动）视为「无冲突」。
  Future<List<DownloadItemState>> preScan(
    List<DownloadItemState> items, {
    required Future<bool> Function(String name) existsIn,
  }) async {
    final colliding = <DownloadItemState>[];
    for (final item in items) {
      if (await existsIn(item.name)) colliding.add(item);
    }
    return colliding;
  }

  /// 按 `name.ext` → `name_1.ext` → `name_2.ext`… 的顺序，取一个保存目标中不存在、
  /// 且不在 [reserved] 中的空闲名（基于 `destination.exists`，禁止 Sync API）。
  Future<String> firstAvailableName(
    String name, {
    Set<String>? reserved,
    required Future<bool> Function(String name) existsIn,
  }) async {
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    var candidate = '${base}_1$ext';
    for (
      var n = 2;
      await existsIn(candidate) || (reserved?.contains(candidate) ?? false);
      n++
    ) {
      candidate = '${base}_$n$ext';
    }
    return candidate;
  }

  /// 按 `name.ext` → `name_1.ext` → `name_2.ext`… 的顺序取空闲名。
  ///
  /// **第一个候选固定是 `name_1.ext`**，不会对 `name.ext` 本身做存在性检查
  /// （实现固定从 `_1` 开始编号，与批量用的 [firstAvailableName] 相同）。例如:
  /// 即使 `data.bin` 不存在也返回 `data_1.bin`（用 `_1` 编号规避冲突始终成立）。
  /// 基于文件实际路径（用于单文件 tmp 下载）。[reserved] 是同一批次内已经
  /// 分配好的目标集合（批次内重名的自动重命名也会用到，LOW#3）。
  String firstAvailablePath(String localPath, {Set<String>? reserved}) {
    final dot = localPath.lastIndexOf('.');
    final base = dot > 0 ? localPath.substring(0, dot) : localPath;
    final ext = dot > 0 ? localPath.substring(dot) : '';
    var candidate = '${base}_1$ext';
    for (
      var n = 2;
      File(candidate).existsSync() || (reserved?.contains(candidate) ?? false);
      n++
    ) {
      candidate = '${base}_$n$ext';
    }
    return candidate;
  }

  /// 应用覆盖确认的决定（`Map<name, OverwriteChoice>`，applyToAll 已展开）。
  ///
  /// - `overwrite`: 置 [DownloadItemState.overwrite]=true，截断并复用保存目标中的同名文件。
  /// - `rename`: 用 `_1` 后缀取空闲名（`destination.exists` + [reserved]，LOW#3），
  ///   并置 overwrite=true（避免决定好的名字被 SAF 侧的自动编号破坏）。
  /// - `skip`: 从队列中排除（isSkipped=true）。
  /// - `cancel`: 置 [CollisionResolveResult.cancelled]=true，报告中断整批
  ///   （#40 batch 模式下不会出现的值，按安全侧处理为中断整批）。
  Future<CollisionResolveResult> resolveDecisions({
    required Map<String, OverwriteChoice> decisions,
    required List<DownloadItemState> items,
    required Set<String> reserved,
    required Future<bool> Function(String name) existsIn,
  }) async {
    final updated = <DownloadItemState>[];
    for (final item in items) {
      switch (decisions[item.name]) {
        case null:
          // 无冲突（或没有决定）的条目保持原样（overwrite=false）。
          updated.add(item);
        case OverwriteChoice.overwrite:
          // 用户明确选择覆盖: 截断并复用保存目标中的同名文件。
          updated.add(item.copyWith(overwrite: true));
        case OverwriteChoice.rename:
          // 把批次内其他条目的目标名也当作已占用来编号，防止重复覆盖（LOW#3）。
          final newName = await firstAvailableName(
            item.name,
            reserved: reserved,
            existsIn: existsIn,
          );
          updated.add(
            item.copyWith(name: newName, localPath: newName, overwrite: true),
          );
        case OverwriteChoice.skip:
          updated.add(item.copyWith(isSkipped: true));
        case OverwriteChoice.cancel:
          // #40 batch 模式下不会出现的值，按安全侧中断整批（idle，不开始传输）。
          return const CollisionResolveResult(items: [], cancelled: true);
      }
    }
    return CollisionResolveResult(items: updated, cancelled: false);
  }
}
