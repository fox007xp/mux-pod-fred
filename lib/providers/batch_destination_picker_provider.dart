import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/download/batch_destination_picker.dart';

/// 提供批量下载目标目录选择器（[BatchDestinationPicker]）的 provider。
///
/// 测试中通过 override 本 provider 注入 mock 实现
/// （避免调用依赖真实平台的目录选择器）。
/// 不使用 autoDispose（跨页面保持状态不被意外销毁）。
final batchDestinationPickerProvider = Provider<BatchDestinationPicker>(
  (ref) => const PlatformBatchDestinationPicker(),
);
