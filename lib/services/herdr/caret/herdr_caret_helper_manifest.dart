// inventory: HERDR-CARET-MANIFEST-000
/// 读取 herdr-caret-helper 发布清单（随 assets 打包）以及
/// 用于平台选择与二进制校验的数据模型。
///
/// manifest 结构（Phase 2b 由 CI 生成并打包进 assets 的固定契约）：
/// ```json
/// {
///   "version": 1,
///   "helperName": "herdr-caret-helper",
///   "platforms": [
///     {
///       "id": "linux-x86_64",
///       "os": "linux",
///       "arch": "x86_64",
///       "asset": "assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper",
///       "size": <int>,
///       "sha256": "<hex>"
///     },
///     { "id": "linux-aarch64", ... }
///   ]
/// }
/// ```
///
/// Phase 3 仅支持 Linux x86_64 / aarch64。非 Linux 或未知架构时
/// [selectFor] 返回 null，由调用方（helper manager）将其归类为 unsupported。
/// 字符串解析与平台选择均为纯 Dart 实现，便于单元测试。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// 预期的 manifest 版本号（未来变更时在此更新固定契约）。
const int kHerdrCaretHelperManifestVersion = 1;

/// manifest 的 asset 路径（须与 pubspec.yaml 中的 assets 注册一致）。
const String kHerdrCaretHelperManifestAsset =
    'assets/herdr-caret-helper/manifest.json';

/// 受支持宿主 OS 的规范化名称（来源于 uname -s 的 "Linux"）。
const String kHerdrCaretHelperOsLinux = 'linux';

/// 将 [raw] 的字节数组转换为用于哈希比对的 hex 字符串（sha256）。
///
/// 同时用于校验本地打包文件与远端已部署的文件。
String hexSha256(List<int> bytes) =>
    sha256.convert(bytes).toString().toLowerCase();

/// manifest 中的单个平台条目。
class HerdrCaretHelperPlatform {
  /// platform ID（例: "linux-x86_64"）。
  final String id;

  /// 规范化 OS 名称（如 "linux"）。
  final String os;

  /// 规范化架构名称（如 "x86_64" / "aarch64"）。
  final String arch;

  /// 打包内 helper 二进制文件的 asset 路径。
  final String asset;

  /// 预期文件字节数。
  final int size;

  /// 期待 sha256（小文字 hex）。
  final String sha256;

  const HerdrCaretHelperPlatform({
    required this.id,
    required this.os,
    required this.arch,
    required this.asset,
    required this.size,
    required this.sha256,
  });

  /// [bytes] 是否与 manifest 中记录的 size 与 sha256 一致。
  ///
  /// size 或 sha256 任一不匹配返回 false（全部匹配才返回 true）。
  bool matchesBytes(Uint8List bytes) =>
      bytes.length == size && hexSha256(bytes) == sha256.toLowerCase();

  @override
  String toString() =>
      'HerdrCaretHelperPlatform($id, os=$os, arch=$arch, '
      'asset=$asset, size=$size, sha256=${sha256.substring(0, 12)}…)';
}

/// manifest 全体。
class HerdrCaretHelperManifest {
  /// manifest 形式 version。
  final int version;

  /// helper 文件名（部署到目标位置后的最终文件名）。
  final String helperName;

  /// 平台条目列表。
  final List<HerdrCaretHelperPlatform> platforms;

  const HerdrCaretHelperManifest({
    required this.version,
    required this.helperName,
    required this.platforms,
  });

  /// 从 JSON 字符串解析（结构非法或 version 不匹配时抛异常，见实现）。
  /// [FormatException]）。
  static HerdrCaretHelperManifest fromJson(String json) {
    final Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException catch (e) {
      throw FormatException('Invalid manifest JSON: ${e.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid manifest JSON: not an object');
    }
    final version = decoded['version'];
    if (version is! int) {
      throw const FormatException('Invalid manifest: version must be int');
    }
    if (version != kHerdrCaretHelperManifestVersion) {
      throw FormatException(
        'Unsupported manifest version: $version '
        '(expected $kHerdrCaretHelperManifestVersion)',
      );
    }
    final helperName = decoded['helperName'];
    if (helperName is! String || helperName.isEmpty) {
      throw const FormatException('Invalid manifest: helperName');
    }
    final rawPlatforms = decoded['platforms'];
    if (rawPlatforms is! List) {
      throw const FormatException('Invalid manifest: platforms must be list');
    }
    final platforms = <HerdrCaretHelperPlatform>[];
    for (final raw in rawPlatforms) {
      if (raw is! Map<String, dynamic>) {
        throw const FormatException(
          'Invalid manifest: platform entry must be object',
        );
      }
      platforms.add(
        HerdrCaretHelperPlatform(
          id: _requireString(raw, 'id'),
          os: _requireString(raw, 'os'),
          arch: _requireString(raw, 'arch'),
          asset: _requireString(raw, 'asset'),
          size: _requireInt(raw, 'size'),
          sha256: _requireString(raw, 'sha256'),
        ),
      );
    }
    if (platforms.isEmpty) {
      throw const FormatException('Invalid manifest: no platforms');
    }
    return HerdrCaretHelperManifest(
      version: version,
      helperName: helperName,
      platforms: platforms,
    );
  }

  /// 从 assets 中读取 manifest。
  ///
  /// [bundle] 省略时使用 [rootBundle]。测试中可注入可替换的 loader
  /// 作为 [loadString]，或直接调用 [HerdrCaretHelperManifest.fromJson]
  /// 进行构造。
  static Future<HerdrCaretHelperManifest> load({
    AssetBundle? bundle,
    String path = kHerdrCaretHelperManifestAsset,
  }) async {
    final text = await (bundle ?? rootBundle).loadString(path);
    return fromJson(text);
  }

  /// 根据 [os]（uname -s）和 [arch]（uname -m）选择匹配的平台条目。
  ///
  /// - OS 转小写规范化（"Linux" → "linux"）。
  /// - 架构别名做规范化（"amd64" → "x86_64"，"arm64" → "aarch64"）。
  /// - 非 Linux、未知架构或 manifest 中不存在的组合返回 null（表示不支持）。
  HerdrCaretHelperPlatform? selectFor(String os, String arch) {
    final normalizedOs = normalizeOs(os);
    final normalizedArch = normalizeArch(arch);
    if (normalizedOs != kHerdrCaretHelperOsLinux) return null;
    for (final platform in platforms) {
      if (normalizeOs(platform.os) == normalizedOs &&
          normalizeArch(platform.arch) == normalizedArch) {
        return platform;
      }
    }
    return null;
  }

  /// 规范化 OS 名称（uname 输出与 manifest 值两边都规范化后再比较）。
  static String normalizeOs(String raw) => raw.trim().toLowerCase();

  /// 规范化架构名称（统一别名，未知架构直接转小写保留）。
  static String normalizeArch(String raw) {
    final normalized = raw.trim().toLowerCase();
    return switch (normalized) {
      'amd64' => 'x86_64',
      'arm64' => 'aarch64',
      _ => normalized,
    };
  }
}

String _requireString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('Invalid manifest: $key must be non-empty string');
  }
  return value;
}

int _requireInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid manifest: $key must be non-negative int');
  }
  return value;
}
