import 'dart:io' show Platform;

import 'package:saf_util/saf_util.dart';

import 'download_destination.dart';
import 'ios_scoped_folder.dart';
import 'saf_destination.dart';

/// 选择批量下载保存目录的选择器抽象接口。
abstract class BatchDestinationPicker {
  /// 让用户选择保存目录并返回对应的 [DownloadDestination]。
  ///
  /// - 取消时返回 `null`。
  /// - 不支持的平台（桌面等）返回 `null`。
  /// - 异常（如选择失败）原样向上传播（由调用方报告错误）。
  Future<DownloadDestination?> pick();
}

/// 按当前运行平台选择保存目标的 [BatchDestinationPicker]。
///
/// - Android：[SafUtil.pickDirectory]（带 writePermission）→ [SafDirectoryDestination]。
/// - iOS：带安全作用域的目录选择 → [IosScopedDirectoryDestination.prepare]。
/// - 其它平台（桌面等）：暂不支持，返回 `null`。
///
/// 测试注入：[isAndroidOverride] / [isIOSOverride]（为 null 时用 [Platform] 按真实平台判断）。
/// 沿用注入平台判断来覆盖各分支测试的既有做法）。
class PlatformBatchDestinationPicker implements BatchDestinationPicker {
  const PlatformBatchDestinationPicker({
    this.isAndroidOverride,
    this.isIOSOverride,
  });

  /// 测试注入用的 Android 判断（null 时取 `Platform.isAndroid`）。
  final bool? isAndroidOverride;

  /// 测试注入用的 iOS 判断（null 时取 `Platform.isIOS`）。
  final bool? isIOSOverride;

  bool get _isAndroid => isAndroidOverride ?? Platform.isAndroid;
  bool get _isIOS => isIOSOverride ?? Platform.isIOS;

  @override
  Future<DownloadDestination?> pick() async {
    if (_isAndroid) {
      final dir = await SafUtil().pickDirectory(writePermission: true);
      if (dir == null) return null; // 取消。
      return SafDirectoryDestination(dir.uri);
    }
    if (_isIOS) {
      final bookmark = await const IosScopedFolder().pickFolder();
      if (bookmark == null) return null; // 取消。
      return IosScopedDirectoryDestination.prepare(bookmark: bookmark);
    }
    return null; // 当前未支持的平台。
  }
}
