import 'package:flutter_muxpod/services/backend/domain/pane_writer.dart';
import 'package:flutter_muxpod/services/backend/domain/wheel_encoder.dart';
import 'package:flutter_muxpod/services/herdr/herdr_keymap.dart';
import 'package:flutter_test/flutter_test.dart';

// 滚动发送编码器（WheelEncoder）的单元测试。
// - P0：编码字符串完全一致（D10、Implementation Plan P0）。
// - encodePage 与 herdr_keymap 的 PPage/NPage（ESC[5~ / ESC[6~）取值相同
//   （调研报告 §2.1、G4 实测）。

void main() {
  group('ScrollSendKind', () {
    test('values 包含 wheel / key 两个值（完全一致）', () {
      expect(ScrollSendKind.values, [ScrollSendKind.wheel, ScrollSendKind.key]);
    });
  });

  group('WheelEncoder.encodeSgr', () {
    test('向上滚动（up=true）返回 ESC[<64;1;1M', () {
      expect(WheelEncoder.encodeSgr(up: true, ticks: 1), '\x1b[<64;1;1M');
    });

    test('向下滚动（up=false）返回 ESC[<65;1;1M', () {
      expect(WheelEncoder.encodeSgr(up: false, ticks: 1), '\x1b[<65;1;1M');
    });

    test('ticks=8 拼接 8 段（合并发送，最多 8 个 tick）', () {
      expect(
        WheelEncoder.encodeSgr(up: true, ticks: 8),
        '\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M'
        '\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M',
      );
      expect(
        WheelEncoder.encodeSgr(up: false, ticks: 8),
        '\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M'
        '\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M',
      );
    });

    test('x/y 默认为 1;1，显式指定时可替换', () {
      expect(WheelEncoder.encodeSgr(up: true, ticks: 1), '\x1b[<64;1;1M');
      expect(
        WheelEncoder.encodeSgr(up: true, ticks: 1, x: 5, y: 3),
        '\x1b[<64;5;3M',
      );
    });

    test('ticks=0 或负数返回空字符串（纯函数，不抛异常）', () {
      expect(WheelEncoder.encodeSgr(up: true, ticks: 0), '');
      expect(WheelEncoder.encodeSgr(up: false, ticks: -1), '');
    });
  });

  group('WheelEncoder.encodePage', () {
    test('向上（up=true）返回 ESC[5~（与 herdr PPage 取值相同）', () {
      expect(WheelEncoder.encodePage(up: true, ticks: 1), '\x1b[5~');
      // 与 herdr_keymap 的 PPage 转义序列取值相同（G4 实测二进制原样透传）。
      final route =
          PaneKeyMap.mapSpecialKey('PPage') as HerdrKeyRouteSendTextEscape;
      expect(route.bytes, '\x1b[5~');
    });

    test('向下（up=false）返回 ESC[6~（与 herdr NPage 取值相同）', () {
      expect(WheelEncoder.encodePage(up: false, ticks: 1), '\x1b[6~');
      final route =
          PaneKeyMap.mapSpecialKey('NPage') as HerdrKeyRouteSendTextEscape;
      expect(route.bytes, '\x1b[6~');
    });

    test('ticks=8 拼接 8 段', () {
      expect(
        WheelEncoder.encodePage(up: true, ticks: 8),
        '\x1b[5~\x1b[5~\x1b[5~\x1b[5~\x1b[5~\x1b[5~\x1b[5~\x1b[5~',
      );
      expect(
        WheelEncoder.encodePage(up: false, ticks: 8),
        '\x1b[6~\x1b[6~\x1b[6~\x1b[6~\x1b[6~\x1b[6~\x1b[6~\x1b[6~',
      );
    });

    test('ticks=0 或负数返回空字符串（纯函数，不抛异常）', () {
      expect(WheelEncoder.encodePage(up: true, ticks: 0), '');
      expect(WheelEncoder.encodePage(up: false, ticks: -3), '');
    });
  });
}
