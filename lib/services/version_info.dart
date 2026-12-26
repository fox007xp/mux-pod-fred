/// 提供构建时注入的版本信息。
///
/// 优先级：
/// 1. APP_VERSION（CI 从发布标签设置）
/// 2. GIT_REF（分支名@提交哈希）
/// 3. 'UNKNOWN'
class VersionInfo {
  static const String _appVersion = String.fromEnvironment('APP_VERSION');
  static const String _gitRef = String.fromEnvironment('GIT_REF');

  static String get version {
    if (_appVersion.isNotEmpty) return _appVersion;
    if (_gitRef.isNotEmpty) return _gitRef;
    return 'UNKNOWN';
  }
}
