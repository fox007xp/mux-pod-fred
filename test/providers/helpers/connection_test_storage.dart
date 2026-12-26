import 'package:flutter_muxpod/services/keychain/secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// connection provider 系测试的 setUp 公共步骤（重置 SharedPreferences 与
/// SecureStorageService 的测试值）。
void resetConnectionStorage() {
  SharedPreferences.setMockInitialValues({});
  SecureStorageService.setTestValues({});
}
