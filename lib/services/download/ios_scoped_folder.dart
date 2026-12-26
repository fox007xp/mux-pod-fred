import 'package:flutter/services.dart';

import 'download_destination.dart';
import 'file_destination.dart';

/// iOS 安全作用域文件夹（UIDocumentPicker 文件夹选择）的
/// MethodChannel 客户端。
///
/// 与原生侧（ios/Runner/ScopedFolderChannel.swift）的
/// `mux.pod/scoped_folder` 通道通信。在 iOS 上向用户选择的文件夹写入
/// 文件需要「获取书签 → 开始作用域访问 → 结束」流程，
/// 该客户端让 Flutter 侧能够执行这一流程。
class IosScopedFolder {
  static const _channel = MethodChannel('mux.pod/scoped_folder');

  const IosScopedFolder();

  /// 显示文件夹选择对话框，返回 base64 编码的安全作用域书签。
  ///
  /// 取消时返回 `null`，选择或生成书签失败时抛出
  /// [PlatformException]。
  Future<String?> pickFolder() {
    return _channel.invokeMethod<String>('pickFolder');
  }

  /// 从 [bookmark]（pickFolder 返回的 base64 书签）开始作用域访问，
  /// 返回文件夹的文件路径。
  ///
  /// 书签非法或失效（stale）等抛出 [PlatformException]。成功后必须用对应的
  /// [stopScope] 结束访问。
  Future<String> startScope(String bookmark) async {
    final path = await _channel.invokeMethod<String>('startScope', bookmark);
    if (path == null) {
      throw PlatformException(
        code: 'scoped_folder_returned_null',
        message: 'startScope returned null',
      );
    }
    return path;
  }

  /// 结束通过 startScope 开始的作用域访问。
  Future<void> stopScope() async {
    await _channel.invokeMethod('stopScope');
  }
}

/// 表示 iOS 安全作用域文件夹的 [DownloadDestination]。
///
/// [prepare] 从书签启动作用域访问，将得到的真实路径委托给
/// [FileDestination]。多个文件写入完成后通过 [dispose] 调用
/// `stopScope` 释放作用域。
///
/// 契约：
/// - [exists] / [open] 在尚未准备好时先延迟执行 [prepare] 等价的
///   startScope 操作，再委托给 [FileDestination]。
/// - [dispose] 结束作用域访问，之后不再调用 [exists] / [open]。
class IosScopedDirectoryDestination implements DownloadDestination {
  /// 选择时得到的安全作用域书签（base64）。
  final String bookmark;

  FileDestination? _delegate;

  IosScopedDirectoryDestination({required this.bookmark});

  /// 从书签启动作用域访问并返回可用的
  /// [IosScopedDirectoryDestination]。
  ///
  /// 启动访问失败时抛出 [PlatformException]。
  static Future<IosScopedDirectoryDestination> prepare({
    required String bookmark,
  }) async {
    final dest = IosScopedDirectoryDestination(bookmark: bookmark);
    await dest._ensurePrepared();
    return dest;
  }

  @override
  Future<bool> exists(String name) async {
    final delegate = await _ensurePrepared();
    return delegate.exists(name);
  }

  @override
  Future<DownloadSink> open(String name, {required bool overwrite}) async {
    final delegate = await _ensurePrepared();
    return delegate.open(name, overwrite: overwrite);
  }

  @override
  Future<void> dispose() async {
    // 释放 iOS 作用域访问（与其它平台不同，这里是必需的）。
    await const IosScopedFolder().stopScope();
    _delegate = null;
  }

  /// 若尚未准备则执行 startScope 以准备好 [FileDestination]。
  Future<FileDestination> _ensurePrepared() async {
    var delegate = _delegate;
    if (delegate != null) return delegate;
    final path = await const IosScopedFolder().startScope(bookmark);
    delegate = FileDestination(path);
    _delegate = delegate;
    return delegate;
  }
}
