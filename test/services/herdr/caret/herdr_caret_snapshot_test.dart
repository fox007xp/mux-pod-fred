// inventory: HERDR-CARET-SNAPSHOT-TEST-000
/// herdr_caret_snapshot.dart 的单元测试。
///
/// 验证 fromHelperJson（正常、(0,0) 合法、visible:false、cursor:null、损坏 JSON、
/// cursor 非 object、越界坐标、protocol 拒绝、paneId 不一致、paneId 格式
/// 校验）以及 isValidPaneId。
library;

import 'dart:convert';

import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

/// 组装 helper stdout 的 JSON。
String helperJson({
  Object? cursor = const {'x': 5, 'y': 3, 'visible': true, 'shape': 0},
  int frameWidth = 80,
  int frameHeight = 24,
  int protocolVersion = 17,
  String paneId = 'w1:p1',
}) => jsonEncode({
  'cursor': cursor,
  'frameWidth': frameWidth,
  'frameHeight': frameHeight,
  'protocolVersion': protocolVersion,
  'paneId': paneId,
});

final fixedAt = DateTime(2026, 1, 1, 12, 0, 0);

void main() {
  group('fromHelperJson', () {
    test('正常: 解析带 cursor 的 JSON', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(),
        expectedPaneId: 'w1:p1',
        capturedAt: fixedAt,
      );
      expect(snap.x, 5);
      expect(snap.y, 3);
      expect(snap.visible, isTrue);
      expect(snap.shape, 0);
      expect(snap.frameWidth, 80);
      expect(snap.frameHeight, 24);
      expect(snap.protocolVersion, 17);
      expect(snap.paneId, 'w1:p1');
      expect(snap.capturedAt, fixedAt);
      expect(snap.hasPosition, isTrue);
      expect(snap.isHidden, isFalse);
    });

    test('(0, 0) 不视为位置未知，而是合法坐标', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(cursor: const {'x': 0, 'y': 0, 'visible': true, 'shape': 0}),
        expectedPaneId: 'w1:p1',
      );
      expect(snap.x, 0);
      expect(snap.y, 0);
      expect(snap.hasPosition, isTrue);
    });

    test('visible: false 视为隐藏', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(
          cursor: const {'x': 1, 'y': 1, 'visible': false, 'shape': 0},
        ),
        expectedPaneId: 'w1:p1',
      );
      expect(snap.visible, isFalse);
      expect(snap.isHidden, isTrue);
    });

    test('cursor: null 是隐藏光标（x/y 为 null、visible 为 false）', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(cursor: null),
        expectedPaneId: 'w1:p1',
      );
      expect(snap.x, isNull);
      expect(snap.y, isNull);
      expect(snap.visible, isFalse);
      expect(snap.shape, 0);
      expect(snap.hasPosition, isFalse);
      // frame 信息照常保留
      expect(snap.frameWidth, 80);
      expect(snap.frameHeight, 24);
    });

    test('损坏的 JSON 抛 FormatException', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          'not json',
          expectedPaneId: 'w1:p1',
        ),
        throwsFormatException,
      );
    });

    test('不是 JSON object 时抛 FormatException', () {
      expect(
        () =>
            HerdrCaretSnapshot.fromHelperJson('[1,2]', expectedPaneId: 'w1:p1'),
        throwsFormatException,
      );
    });

    test('cursor 既不是 object 也不是 null 时抛 FormatException', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(cursor: 5),
          expectedPaneId: 'w1:p1',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('cursor'),
          ),
        ),
      );
    });

    test('越界坐标（超过 u16）抛 FormatException', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(
            cursor: const {
              'x': kHerdrCaretU16Max + 1,
              'y': 0,
              'visible': true,
              'shape': 0,
            },
          ),
          expectedPaneId: 'w1:p1',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('x'),
          ),
        ),
      );
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(
            cursor: const {'x': 0, 'y': -1, 'visible': true, 'shape': 0},
          ),
          expectedPaneId: 'w1:p1',
        ),
        throwsFormatException,
      );
    });

    test('恰好等于 u16 上限（0xFFFF）时允许', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(
          cursor: const {
            'x': kHerdrCaretU16Max,
            'y': kHerdrCaretU16Max,
            'visible': true,
            'shape': 0,
          },
        ),
        expectedPaneId: 'w1:p1',
      );
      expect(snap.x, kHerdrCaretU16Max);
      expect(snap.y, kHerdrCaretU16Max);
    });

    test('shape 超过 u8 时抛 FormatException', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(
            cursor: const {
              'x': 0,
              'y': 0,
              'visible': true,
              'shape': kHerdrCaretShapeMax + 1,
            },
          ),
          expectedPaneId: 'w1:p1',
        ),
        throwsFormatException,
      );
    });

    test('protocolVersion 18 被拒绝（只接受 17/20）', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(protocolVersion: 18),
          expectedPaneId: 'w1:p1',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('protocolVersion'),
          ),
        ),
      );
    });

    test('protocolVersion 20 被允许', () {
      final snap = HerdrCaretSnapshot.fromHelperJson(
        helperJson(protocolVersion: 20),
        expectedPaneId: 'w1:p1',
      );
      expect(snap.protocolVersion, 20);
    });

    test('paneId 不一致时抛 FormatException（stale 检测）', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(paneId: 'w1:p2'),
          expectedPaneId: 'w1:p1',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Pane id mismatch'),
          ),
        ),
      );
    });

    test('paneId 为空时抛 FormatException', () {
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(paneId: ''),
          expectedPaneId: '',
        ),
        throwsFormatException,
      );
    });

    test('paneId 为 65 个字符时抛 FormatException', () {
      final longPaneId = 'a' * 65;
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(paneId: longPaneId),
          expectedPaneId: longPaneId,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('paneId'),
          ),
        ),
      );
    });

    test('paneId 含控制字符时抛 FormatException', () {
      const ctlPaneId = 'w1:p\x01';
      expect(
        () => HerdrCaretSnapshot.fromHelperJson(
          helperJson(paneId: ctlPaneId),
          expectedPaneId: ctlPaneId,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('paneId'),
          ),
        ),
      );
    });
  });

  group('isValidPaneId', () {
    test('普通 paneId（w1:p1）为 true', () {
      expect(HerdrCaretSnapshot.isValidPaneId('w1:p1'), isTrue);
      expect(HerdrCaretSnapshot.isValidPaneId('w12:p3'), isTrue);
    });

    test('空字符串为 false', () {
      expect(HerdrCaretSnapshot.isValidPaneId(''), isFalse);
    });

    test('65 个字符及以上为 false', () {
      expect(HerdrCaretSnapshot.isValidPaneId('a' * 64), isTrue);
      expect(HerdrCaretSnapshot.isValidPaneId('a' * 65), isFalse);
    });

    test('控制字符为 false（小于 0x20、大于 0x7E）', () {
      expect(HerdrCaretSnapshot.isValidPaneId('w1:p\x01'), isFalse);
      expect(HerdrCaretSnapshot.isValidPaneId('w1:p\x7F'), isFalse);
    });
  });
}
