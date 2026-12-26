// inventory: HERDR-CARET-MANIFEST-TEST-000
/// herdr_caret_helper_manifest.dart 的单元测试。
///
/// 验证 fromJson（正常、损坏、version 不一致、空 platforms）、selectFor
///（Linux x86_64/aarch64 命中、amd64/arm64 归一化、非 Linux 或未知架构返回 null）、
/// matchesBytes（size/sha256 一致与不一致）与 hexSha256。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

/// 测试用 fixture 字节序列（sha256 需与 manifest 中的值保持同步）。
Uint8List _helperBytes() => Uint8List.fromList([1, 2, 3, 4]);

/// 标准 manifest（含 linux-x86_64 和 linux-aarch64 两个平台）。
HerdrCaretHelperManifest _manifest({List<Map<String, dynamic>>? platforms}) {
  final bytes = _helperBytes();
  return HerdrCaretHelperManifest.fromJson(
    jsonEncode({
      'version': 1,
      'helperName': 'herdr-caret-helper',
      'platforms':
          platforms ??
          [
            {
              'id': 'linux-x86_64',
              'os': 'linux',
              'arch': 'x86_64',
              'asset':
                  'assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper',
              'size': bytes.length,
              'sha256': hexSha256(bytes),
            },
            {
              'id': 'linux-aarch64',
              'os': 'linux',
              'arch': 'aarch64',
              'asset':
                  'assets/herdr-caret-helper/linux-aarch64/herdr-caret-helper',
              'size': bytes.length,
              'sha256': hexSha256(bytes),
            },
          ],
    }),
  );
}

Map<String, dynamic> _platform({
  String id = 'linux-x86_64',
  String os = 'linux',
  String arch = 'x86_64',
  String asset = 'assets/helper',
}) {
  final bytes = _helperBytes();
  return {
    'id': id,
    'os': os,
    'arch': arch,
    'asset': asset,
    'size': bytes.length,
    'sha256': hexSha256(bytes),
  };
}

void main() {
  group('fromJson', () {
    test('正常 manifest 能正确解析', () {
      final manifest = _manifest();
      expect(manifest.version, 1);
      expect(manifest.helperName, 'herdr-caret-helper');
      expect(manifest.platforms, hasLength(2));
      final x86 = manifest.platforms[0];
      expect(x86.id, 'linux-x86_64');
      expect(x86.os, 'linux');
      expect(x86.arch, 'x86_64');
      expect(
        x86.asset,
        'assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper',
      );
      expect(x86.size, _helperBytes().length);
      expect(x86.sha256, hexSha256(_helperBytes()));
    });

    test('损坏的 JSON 抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson('{ not json'),
        throwsFormatException,
      );
    });

    test('非 JSON 对象抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson('[1, 2, 3]'),
        throwsFormatException,
      );
    });

    test('version 不是 int 时抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 'one',
            'helperName': 'x',
            'platforms': [_platform()],
          }),
        ),
        throwsFormatException,
      );
    });

    test('version 不一致抛 FormatException（消息中包含期望版本号）', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 2,
            'helperName': 'x',
            'platforms': [_platform()],
          }),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('expected $kHerdrCaretHelperManifestVersion'),
          ),
        ),
      );
    });

    test('helperName 为空或缺失时抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 1,
            'helperName': '',
            'platforms': [_platform()],
          }),
        ),
        throwsFormatException,
      );
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 1,
            'platforms': [_platform()],
          }),
        ),
        throwsFormatException,
      );
    });

    test('platforms 为空列表时抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 1,
            'helperName': 'x',
            'platforms': <Object>[],
          }),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('no platforms'),
          ),
        ),
      );
    });

    test('platforms 缺失或不是列表时抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({'version': 1, 'helperName': 'x'}),
        ),
        throwsFormatException,
      );
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 1,
            'helperName': 'x',
            'platforms': 'not-a-list',
          }),
        ),
        throwsFormatException,
      );
    });

    test('platform 条目缺少必填字段时抛 FormatException', () {
      expect(
        () => HerdrCaretHelperManifest.fromJson(
          jsonEncode({
            'version': 1,
            'helperName': 'x',
            'platforms': [
              {
                'id': 'linux-x86_64',
                'os': 'linux',
                'arch': 'x86_64',
                'asset': 'a',
                'size': 4,
              },
            ],
          }),
        ),
        throwsFormatException,
      );
    });
  });

  group('selectFor', () {
    final manifest = _manifest();

    test('Linux / x86_64 匹配到 linux-x86_64', () {
      expect(manifest.selectFor('Linux', 'x86_64')?.id, 'linux-x86_64');
      expect(manifest.selectFor('linux', 'x86_64')?.id, 'linux-x86_64');
    });

    test('Linux / aarch64 匹配到 linux-aarch64', () {
      expect(manifest.selectFor('Linux', 'aarch64')?.id, 'linux-aarch64');
    });

    test('amd64 归一化为 x86_64', () {
      expect(manifest.selectFor('linux', 'amd64')?.id, 'linux-x86_64');
    });

    test('arm64 归一化为 aarch64', () {
      expect(manifest.selectFor('linux', 'arm64')?.id, 'linux-aarch64');
    });

    test('Darwin（非 Linux）返回 null', () {
      expect(manifest.selectFor('Darwin', 'x86_64'), isNull);
      expect(manifest.selectFor('darwin', 'arm64'), isNull);
    });

    test('未知架构返回 null', () {
      expect(manifest.selectFor('linux', 'mips64'), isNull);
    });

    test('manifest 中不存在的组合（linux / i386）返回 null', () {
      expect(manifest.selectFor('linux', 'i386'), isNull);
    });
  });

  group('matchesBytes', () {
    test('size 与 sha256 都一致时返回 true', () {
      expect(_x86Platform().matchesBytes(_helperBytes()), isTrue);
    });

    test('size 不一致时返回 false', () {
      final platform = _x86Platform();
      final wrongSize = Uint8List.fromList([1, 2, 3]);
      expect(platform.matchesBytes(wrongSize), isFalse);
    });

    test('sha256 不一致返回 false（size 一致）', () {
      final platform = _x86Platform();
      final wrongBytes = Uint8List.fromList([1, 2, 3, 5]);
      expect(platform.matchesBytes(wrongBytes), isFalse);
    });

    test('manifest 中的 sha256 是大写 hex 也能匹配', () {
      final bytes = _helperBytes();
      final platform = HerdrCaretHelperPlatform(
        id: 'linux-x86_64',
        os: 'linux',
        arch: 'x86_64',
        asset: 'assets/helper',
        size: bytes.length,
        sha256: hexSha256(bytes).toUpperCase(),
      );
      expect(platform.matchesBytes(bytes), isTrue);
    });
  });

  group('hexSha256', () {
    test('返回 64 位小写十六进制字符串', () {
      final digest = hexSha256(utf8.encode('abc'));
      expect(
        digest,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });
}

/// 返回 linux-x86_64 平台条目（供 matchesBytes 测试使用）。
HerdrCaretHelperPlatform _x86Platform() {
  final bytes = _helperBytes();
  return HerdrCaretHelperPlatform(
    id: 'linux-x86_64',
    os: 'linux',
    arch: 'x86_64',
    asset: 'assets/helper',
    size: bytes.length,
    sha256: hexSha256(bytes),
  );
}
