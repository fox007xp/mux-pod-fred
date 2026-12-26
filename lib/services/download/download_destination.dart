import 'dart:typed_data';

/// 用于向保存目标写入单个文件的字节流接口（契约）。
///
/// 屏蔽各平台特有的保存实现（本地文件、SAF、iOS 安全作用域目录）差异。
/// 调用方（传输任务层）按分块调用 [add]，完成时调用 [close]，
/// 取消或失败时调用 [deletePartial]。
///
/// 契約:
/// - [add] 在每个分块边界调用（实现应顺序 flush，不在内存中积攒数据）。
/// - [close] 在成功完成时做最后一次 flush 并关闭；之后不再调用 [add]。
/// - [deletePartial] 为尽力而为操作，**绝不抛异常**（清理失败静默忽略）。
abstract class DownloadSink {
  /// 追加写入 [bytes] 字节数据。
  ///
  /// 实现上可在每次调用时 flush（保持内存占用稳定）。
  Future<void> add(Uint8List bytes);

  /// flush 并关闭写入流。
  Future<void> close();

  /// 删除部分写入的文件（尽力而为，不抛异常）。
  ///
  /// 在取消或失败时调用。实现上若尚未关闭则先尝试 flush，再尝试删除；
  /// 两者失败均静默忽略。
  Future<void> deletePartial();
}

/// 下载目标目录的抽象。
///
/// 统一各平台的保存目录（本地目录 / Android SAF 目录树 /
/// iOS 安全作用域文件夹）。批量下载在同一个 [DownloadDestination] 上多次 [open] 写入多个文件。
/// [DownloadDestination] 上多次 [open] 写入多个文件。
///
/// 契約:
/// - [exists] 检查同名文件是否存在（用于覆盖冲突预扫描）。
/// - [open] 以保存名 [name] 打开写入流。`overwrite:true` 截断覆盖已有文件，
/// `false` 则**新建文件**（可能由保存目标实现自动编号命名）。
/// - [dispose] 释放目标目录资源（用于 iOS 作用域解除，其它平台
/// （Android SAF、本地目录）为 no-op）。在写完多个文件后仅调用一次。
abstract class DownloadDestination {
  /// 保存目录中是否存在名为 [name] 的文件。
  Future<bool> exists(String name);

  /// 以名称 [name] 打开写入流。
  ///
  /// - [overwrite]：为 `true` 时截断复用已有文件，为 `false` 时新建文件
  /// （SAF 会自动编号；本地存储则由调用方已通过 [exists] 确认不存在同名文件）。
  Future<DownloadSink> open(String name, {required bool overwrite});

  /// 释放保存目标的资源（用于 iOS 目录权限解除，其它平台为 no-op）。
  Future<void> dispose();
}
