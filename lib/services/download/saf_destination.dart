import 'dart:typed_data';

import 'package:saf_stream/saf_stream.dart';
import 'package:saf_stream/saf_stream_platform_interface.dart';
import 'package:saf_util/saf_util.dart';

import 'download_destination.dart';

/// 基于 Android 存储访问框架（SAF）目录树 URI 的 [DownloadDestination]。
///
/// 保存用户选中的文件夹授权 URI（`content://…/tree/…`，带写入权限）到
/// [treeUri]，通过 SAF 执行文件存在检查、写入与删除。
///
/// 作为保存目标的特性说明：
/// - [exists]：检查 `SafUtil.child(treeUri, [name])` 是否非 null。
/// - [open]：通过 `SafStream.startWriteStream` 打开原生写入流。
/// `overwrite:true` **复用并截断**已有文件；`false` 则**始终新建**，
/// 由 SAF 侧自动编号（如 `name (1).ext`）。
/// - [dispose]：SAF 不需要解除目录权限（URI 在 pickDirectory 时已授予持久权限），
/// 因此为 no-op。
class SafDirectoryDestination implements DownloadDestination {
  /// SAF 文件夹树 URI 字符串。
  final String treeUri;

  SafDirectoryDestination(this.treeUri);

  @override
  Future<bool> exists(String name) async {
    final childFile = await SafUtil().child(treeUri, [name]);
    return childFile != null;
  }

  @override
  Future<DownloadSink> open(String name, {required bool overwrite}) async {
    final info = await SafStream().startWriteStream(
      treeUri,
      name,
      'application/octet-stream',
      overwrite: overwrite,
    );
    return SafSink(info);
  }

  @override
  Future<void> dispose() async {
    // SAF 无需解除权限（pickDirectory 时的写入权限已持久化），故为 no-op。
  }
}

/// [SafDirectoryDestination] 打开的写入流实现。
///
/// 持有 [SafWriteStreamInfo]（会话信息 + 创建/使用的文件 URI），将 [add] 的数据
/// 通过 `SafStream.writeChunk` 发送到原生层；关闭时通过 [SafStream.endWriteStream]
/// 完成提交。
class SafSink implements DownloadSink {
  final SafWriteStreamInfo _info;
  bool _closed = false;

  SafSink(this._info);

  @override
  Future<void> add(Uint8List bytes) {
    if (_closed) {
      throw StateError('SafSink is closed');
    }
    // SAF 流的 writeChunk 直接写入原生层，无需额外 flush。
    return SafStream().writeChunk(_info.session, bytes);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await SafStream().endWriteStream(_info.session);
  }

  @override
  Future<void> deletePartial() async {
    // 先 endWriteStream（尽力而为），再删除已创建的文件（尽力而为）。
    // 两者失败都静默忽略（与 SFTP 下载的清理行为对称）。
    try {
      await close();
    } catch (_) {
      // 静默忽略异常。
    }
    try {
      await SafUtil().delete(_info.fileResult.uri.toString(), false);
    } catch (_) {
      // 静默忽略异常。无法删除的残留文件由调用方的错误上报处理。
    }
  }
}
