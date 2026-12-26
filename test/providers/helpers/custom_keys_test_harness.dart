import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/providers/custom_keys_provider.dart';

/// custom_keys 测试共用准备步骤（实测 33 个测试都会执行的最小路径）。
///
/// 把 `setMockInitialValues` → 创建 container → `addTearDown(dispose)` →
/// 等待异步 load 完成 → `read(customKeysProvider)`（触发 build + `_load`）
/// 整合为一个函数，各测试的断言在其后编写。
Future<ProviderContainer> createCustomKeysContainer({
  Map<String, Object> initialValues = const {},
}) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await Future<void>.delayed(Duration.zero);
  container.read(customKeysProvider);
  return container;
}
