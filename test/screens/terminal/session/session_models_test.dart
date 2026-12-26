// 验证 TerminalViewData.hyperlinks（copyWith 哨兵值）与
// paneHyperlinksEquals（herdr OSC 8 超链接实验功能）。
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/screens/terminal/session/session_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _linkA = PaneHyperlinks(
  frameWidth: 80,
  frameHeight: 24,
  links: [
    PaneHyperlink(
      url: 'https://example.com/',
      ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 5)],
    ),
  ],
  rowFingerprints: {0: '9f1c000000000000'},
);

void main() {
  group('TerminalViewData.hyperlinks', () {
    test('默认为 null（不影响既有 tmux / caret 路径）', () {
      const view = TerminalViewData();
      expect(view.hyperlinks, isNull);
    });

    test('copyWith 未指定时保持现状', () {
      const view = TerminalViewData(hyperlinks: _linkA);
      final copied = view.copyWith(content: 'x');
      expect(copied.hyperlinks, same(_linkA));
    });

    test('用 copyWith(hyperlinks: null) 可以显式清除', () {
      const view = TerminalViewData(hyperlinks: _linkA);
      final copied = view.copyWith(hyperlinks: null);
      expect(copied.hyperlinks, isNull);
    });

    test('用 copyWith(hyperlinks: value) 可以替换', () {
      const view = TerminalViewData(hyperlinks: _linkA);
      const other = PaneHyperlinks(frameWidth: 100, frameHeight: 30);
      final copied = view.copyWith(hyperlinks: other);
      expect(copied.hyperlinks, same(other));
    });

    test('caret 与 hyperlinks 可以独立 copyWith', () {
      const caret = PaneCaret(x: 1, y: 2, visible: true);
      const view = TerminalViewData(caret: caret, hyperlinks: _linkA);
      final copied = view.copyWith(hyperlinks: null);
      expect(copied.caret, same(caret));
      expect(copied.hyperlinks, isNull);
    });
  });

  group('paneHyperlinksEquals', () {
    test('同一实例不比较值，直接为 true', () {
      expect(paneHyperlinksEquals(_linkA, _linkA), isTrue);
    });

    test('两者都为 null 时为 true', () {
      expect(paneHyperlinksEquals(null, null), isTrue);
    });

    test('只有一方为 null 时为 false', () {
      expect(paneHyperlinksEquals(_linkA, null), isFalse);
      expect(paneHyperlinksEquals(null, _linkA), isFalse);
    });

    test('能检测出 frameWidth/frameHeight/truncated 的差异', () {
      const other = PaneHyperlinks(
        frameWidth: 81,
        frameHeight: 24,
        links: [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 5)],
          ),
        ],
        rowFingerprints: {0: '9f1c000000000000'},
      );
      expect(paneHyperlinksEquals(_linkA, other), isFalse);
    });

    test('links 内容（url、range）相同时，不同实例也为 true', () {
      const other = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 24,
        links: [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 5)],
          ),
        ],
        rowFingerprints: {0: '9f1c000000000000'},
      );
      expect(paneHyperlinksEquals(_linkA, other), isTrue);
    });

    test('range 范围不同时为 false', () {
      const other = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 24,
        links: [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 6)],
          ),
        ],
        rowFingerprints: {0: '9f1c000000000000'},
      );
      expect(paneHyperlinksEquals(_linkA, other), isFalse);
    });

    test('rowFingerprints 的值不同时为 false', () {
      const other = PaneHyperlinks(
        frameWidth: 80,
        frameHeight: 24,
        links: [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [PaneHyperlinkRange(row: 0, startCol: 0, endCol: 5)],
          ),
        ],
        rowFingerprints: {0: 'ffffffffffffffff'},
      );
      expect(paneHyperlinksEquals(_linkA, other), isFalse);
    });

    test('links 的条数不同时为 false', () {
      const other = PaneHyperlinks(frameWidth: 80, frameHeight: 24);
      expect(paneHyperlinksEquals(_linkA, other), isFalse);
    });
  });
}
