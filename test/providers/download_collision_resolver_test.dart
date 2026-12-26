import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_collision_resolver.dart';
import 'package:flutter_muxpod/providers/download_state.dart';
import 'package:flutter_muxpod/services/sftp/overwrite_choice.dart';

void main() {
  const resolver = DownloadCollisionResolver();

  DownloadItemState item(String name, {bool overwrite = false}) =>
      DownloadItemState(
        remotePath: '/remote/$name',
        name: name,
        localPath: name,
        overwrite: overwrite,
      );

  group('DownloadCollisionResolver.firstAvailableName', () {
    test('若保存目标不存在则从 name_1 开始编号', () async {
      var calls = <String>[];
      Future<bool> exists(String n) async {
        calls.add(n);
        return false;
      }

      final result = await resolver.firstAvailableName(
        'data.bin',
        existsIn: exists,
      );

      expect(result, 'data_1.bin');
      expect(calls, ['data_1.bin']);
    });

    test('跳过 repo 中已有的名字并分配下一个编号', () async {
      final exists = <String>{'data_1.bin'};

      final result = await resolver.firstAvailableName(
        'data.bin',
        reserved: exists,
        existsIn: (_) async => false,
      );

      expect(result, 'data_2.bin');
    });

    test('跳过 destination 中已有的名字并分配下一个编号', () async {
      final exists = <String>{'data_1.bin', 'data_2.bin'};

      final result = await resolver.firstAvailableName(
        'data.bin',
        existsIn: (n) async => exists.contains(n),
      );

      expect(result, 'data_3.bin');
    });

    test('无扩展名的名字在末尾加 `_1`', () async {
      final result = await resolver.firstAvailableName(
        'README',
        existsIn: (_) async => false,
      );

      expect(result, 'README_1');
    });
  });

  group('DownloadCollisionResolver.firstAvailablePath', () {
    test('始终从 _1 开始编号（即使真实文件不存在也返回 name_1）', () {
      final result = resolver.firstAvailablePath('/tmp/sftp_download/a.txt');

      expect(result, '/tmp/sftp_download/a_1.txt');
    });

    test('真实文件存在时分配下一个编号', () {
      final dir = Directory.systemTemp.createTempSync('collision_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/a_1.txt').writeAsStringSync('x');
      File('${dir.path}/a_2.txt').writeAsStringSync('x');

      final result = resolver.firstAvailablePath('${dir.path}/a.txt');

      expect(result, '${dir.path}/a_3.txt');
    });

    test('跳过包含在 reserved 中的名字', () {
      final result = resolver.firstAvailablePath(
        '/tmp/a.txt',
        reserved: {'/tmp/a_1.txt'},
      );

      expect(result, '/tmp/a_2.txt');
    });
  });

  group('DownloadCollisionResolver.preScan', () {
    test('只返回保存目标中已存在名字的条目作为冲突项', () async {
      final exists = <String>{'b.txt'};
      final items = [item('a.txt'), item('b.txt'), item('c.txt')];

      final colliding = await resolver.preScan(
        items,
        existsIn: (n) async => exists.contains(n),
      );

      expect(colliding.map((i) => i.name), ['b.txt']);
    });
  });

  group('DownloadCollisionResolver.resolveDecisions', () {
    test('无决策（null）时原样保留', () async {
      final items = [item('a.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {},
        items: items,
        reserved: {},
        existsIn: (_) async => false,
      );

      expect(result.cancelled, isFalse);
      expect(result.items.single.overwrite, isFalse);
      expect(result.items.single.isSkipped, isFalse);
    });

    test('overwrite 决策将 overwrite 设为 true', () async {
      final items = [item('a.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {'a.txt': OverwriteChoice.overwrite},
        items: items,
        reserved: {},
        existsIn: (_) async => false,
      );

      expect(result.items.single.overwrite, isTrue);
      expect(result.items.single.name, 'a.txt');
    });

    test('rename 决策分配 _1 序号并设 overwrite=true', () async {
      final items = [item('a.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {'a.txt': OverwriteChoice.rename},
        items: items,
        reserved: {'a.txt'},
        existsIn: (_) async => false,
      );

      final renamed = result.items.single;
      expect(renamed.name, 'a_1.txt');
      expect(renamed.localPath, 'a_1.txt');
      expect(renamed.overwrite, isTrue);
    });

    test('skip 决策将 isSkipped 设为 true', () async {
      final items = [item('a.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {'a.txt': OverwriteChoice.skip},
        items: items,
        reserved: {},
        existsIn: (_) async => false,
      );

      expect(result.items.single.isSkipped, isTrue);
    });

    test('cancel 决策返回 cancelled=true 且 items 为空', () async {
      final items = [item('a.txt'), item('b.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {'a.txt': OverwriteChoice.cancel},
        items: items,
        reserved: {},
        existsIn: (_) async => false,
      );

      expect(result.cancelled, isTrue);
      expect(result.items, isEmpty);
    });

    test('rename 分配序号时避开批次内其它条目的目标名（reserved）', () async {
      // // 批次内同时有 a.txt 和 a_1.txt（LOW#3：其它条目的目标名也已预留）。
      final items = [item('a.txt'), item('a_1.txt')];

      final result = await resolver.resolveDecisions(
        decisions: {'a.txt': OverwriteChoice.rename},
        items: items,
        reserved: {'a.txt', 'a_1.txt'},
        existsIn: (_) async => false,
      );

      expect(result.items.first.name, 'a_2.txt');
    });
  });
}
