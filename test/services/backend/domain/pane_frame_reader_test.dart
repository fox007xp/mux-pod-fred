// 验证 PaneHyperlink 系列值对象与 PaneFrame.toSnapshot() 的传递
// （herdr OSC 8 超链接实验功能）。
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PaneHyperlinkRange / PaneHyperlink / PaneHyperlinks', () {
    test('默认值为空的链接列表、指纹，truncated=false', () {
      const hyperlinks = PaneHyperlinks(frameWidth: 80, frameHeight: 24);
      expect(hyperlinks.links, isEmpty);
      expect(hyperlinks.rowFingerprints, isEmpty);
      expect(hyperlinks.truncated, isFalse);
    });

    test('保留传入的值（含跨行链接的多个 range）', () {
      const hyperlinks = PaneHyperlinks(
        frameWidth: 120,
        frameHeight: 40,
        truncated: true,
        links: [
          PaneHyperlink(
            url: 'https://example.com/',
            ranges: [
              PaneHyperlinkRange(row: 3, startCol: 10, endCol: 24),
              PaneHyperlinkRange(row: 4, startCol: 0, endCol: 5),
            ],
          ),
        ],
        rowFingerprints: {3: '9f1c000000000000', 4: '03ab000000000000'},
      );
      expect(hyperlinks.frameWidth, 120);
      expect(hyperlinks.frameHeight, 40);
      expect(hyperlinks.truncated, isTrue);
      expect(hyperlinks.links, hasLength(1));
      expect(hyperlinks.links.single.url, 'https://example.com/');
      expect(hyperlinks.links.single.ranges, hasLength(2));
      expect(hyperlinks.links.single.ranges.first.row, 3);
      expect(hyperlinks.links.single.ranges.first.startCol, 10);
      expect(hyperlinks.links.single.ranges.first.endCol, 24);
      expect(hyperlinks.rowFingerprints[3], '9f1c000000000000');
      expect(hyperlinks.rowFingerprints[4], '03ab000000000000');
    });
  });

  group('PaneFrame.hyperlinks / toSnapshot()', () {
    test('未指定时为 null（不影响既有 tmux / caret 路径）', () {
      const frame = PaneFrame(content: 'hello');
      expect(frame.hyperlinks, isNull);
      final snapshot = frame.toSnapshot();
      expect(snapshot.hyperlinks, isNull);
      // 既有字段（content/geometry/cursor/paneMode/hasAnsi/caret）保持不变。
      expect(snapshot.content, 'hello');
      expect(snapshot.caret, isNull);
    });

    test('hyperlinks 在 toSnapshot() 中原样传递', () {
      const hyperlinks = PaneHyperlinks(frameWidth: 80, frameHeight: 24);
      const frame = PaneFrame(content: 'hello', hyperlinks: hyperlinks);
      final snapshot = frame.toSnapshot();
      expect(snapshot.hyperlinks, same(hyperlinks));
    });

    test('同时指定 caret 与 hyperlinks 时两者各自独立传递', () {
      const caret = PaneCaret(x: 1, y: 2, visible: true);
      const hyperlinks = PaneHyperlinks(frameWidth: 80, frameHeight: 24);
      const frame = PaneFrame(
        content: 'hello',
        caret: caret,
        hyperlinks: hyperlinks,
      );
      final snapshot = frame.toSnapshot();
      expect(snapshot.caret, same(caret));
      expect(snapshot.hyperlinks, same(hyperlinks));
    });
  });
}
