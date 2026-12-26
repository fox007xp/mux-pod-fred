/// herdr_hyperlink_json.dart（`hyperlinks`/`scrollback-links` 共用的
/// 字段校验）的单元测试。
///
/// 该函数不依赖 protocol allow-list，
/// 因此可以脱离 herdr_hyperlink_helper_manager_test.dart / herdr_scrollback_link_helper_
/// manager_test.dart，单独确认核心校验逻辑。
library;

import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_json.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _base({
  int frameWidth = 120,
  int frameHeight = 40,
  bool truncated = false,
  List<Map<String, Object?>> links = const [
    {
      'url': 'https://example.com/',
      'ranges': [
        [3, 10, 24],
      ],
    },
  ],
  List<List<Object?>> rowHashes = const [
    [3, '9f1c000000000000'],
  ],
}) => {
  'frameWidth': frameWidth,
  'frameHeight': frameHeight,
  'truncated': truncated,
  'links': links,
  'rowHashes': rowHashes,
};

void main() {
  group('parseHyperlinkFields 成功', () {
    test('把正常 JSON 转成 PaneHyperlinks', () {
      final result = parseHyperlinkFields(_base());
      expect(result.frameWidth, 120);
      expect(result.frameHeight, 40);
      expect(result.truncated, isFalse);
      expect(result.links.single.url, 'https://example.com/');
      expect(result.links.single.ranges.single.row, 3);
      expect(result.links.single.ranges.single.startCol, 10);
      expect(result.links.single.ranges.single.endCol, 24);
      expect(result.rowFingerprints, {3: '9f1c000000000000'});
    });

    test('没有链接时为空列表、空映射', () {
      final result = parseHyperlinkFields(
        _base(links: const [], rowHashes: const []),
      );
      expect(result.links, isEmpty);
      expect(result.rowFingerprints, isEmpty);
    });

    test('links / ranges / rowFingerprints 是 unmodifiable', () {
      final result = parseHyperlinkFields(_base());
      expect(
        () => result.links.add(result.links.first),
        throwsUnsupportedError,
      );
      expect(
        () => result.links.single.ranges.add(result.links.single.ranges.first),
        throwsUnsupportedError,
      );
      expect(() => result.rowFingerprints[99] = 'x', throwsUnsupportedError);
    });

    test('正确转换多行、多链接', () {
      final result = parseHyperlinkFields(
        _base(
          links: const [
            {
              'url': 'https://a.example/',
              'ranges': [
                [0, 0, 5],
              ],
            },
            {
              'url': 'https://b.example/',
              'ranges': [
                [1, 0, 3],
                [2, 0, 3],
              ],
            },
          ],
          rowHashes: const [
            [0, '0000000000000001'],
            [1, '0000000000000002'],
            [2, '0000000000000003'],
          ],
        ),
      );
      expect(result.links, hasLength(2));
      expect(result.links[1].ranges, hasLength(2));
      expect(result.rowFingerprints.length, 3);
    });
  });

  group('parseHyperlinkFields 失败（类型、尺寸）', () {
    test('frameWidth 不是 u16 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(_base()..['frameWidth'] = -1),
        throwsFormatException,
      );
      expect(
        () => parseHyperlinkFields(_base()..['frameWidth'] = 0x10000),
        throwsFormatException,
      );
      expect(
        () => parseHyperlinkFields(_base()..['frameWidth'] = 'x'),
        throwsFormatException,
      );
    });

    test('frameHeight 不是 u16 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(_base()..['frameHeight'] = -1),
        throwsFormatException,
      );
    });

    test('truncated 不是 bool 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(_base()..['truncated'] = 'yes'),
        throwsFormatException,
      );
    });

    test('links 不是数组时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(_base()..['links'] = 'x'),
        throwsFormatException,
      );
    });

    test('rowHashes 不是数组时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(_base()..['rowHashes'] = 'x'),
        throwsFormatException,
      );
    });
  });

  group('parseHyperlinkFields 失败（范围边界）', () {
    test('range 的 row 大于等于 frameHeight 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            frameHeight: 40,
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [40, 0, 5],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('range 的 endCol 大于等于 frameWidth 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            frameWidth: 120,
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [3, 0, 120],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('range 的 startCol > endCol 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            links: const [
              {
                'url': 'https://example.com/',
                'ranges': [
                  [3, 24, 10],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('links[].ranges 为空数组时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            links: const [
              {'url': 'https://example.com/', 'ranges': <Object?>[]},
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('rowHashes 的 row 大于等于 frameHeight 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            frameHeight: 40,
            rowHashes: const [
              [40, '9f1c000000000000'],
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('rowHashes 的 row 重复时抛 FormatException（防止静默覆盖）', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            rowHashes: const [
              [3, '9f1c000000000000'],
              [3, '03ab000000000000'],
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('rowHashes 的 hex 不是 16 位小写 hex 时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            rowHashes: const [
              [3, 'ABCD'],
            ],
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => parseHyperlinkFields(
          _base(
            rowHashes: const [
              [3, '9f1c00000000000'],
            ],
          ),
        ),
        throwsFormatException,
        reason: '15 位（太短）也要拒绝',
      );
    });
  });

  group('parseHyperlinkFields 失败（URL 校验）', () {
    test('url 为空字符串时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            links: const [
              {
                'url': '',
                'ranges': [
                  [3, 0, 5],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('url 含 C0 控制字符时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            links: const [
              {
                'url': 'https://example.com/\x07evil',
                'ranges': [
                  [3, 10, 24],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('url 含 DEL（0x7F）时抛 FormatException', () {
      expect(
        () => parseHyperlinkFields(
          _base(
            links: const [
              {
                'url': 'https://example.com/\x7Fevil',
                'ranges': [
                  [3, 10, 24],
                ],
              },
            ],
          ),
        ),
        throwsFormatException,
      );
    });

    test('普通 URL（含查询串、锚点）被允许', () {
      final result = parseHyperlinkFields(
        _base(
          links: const [
            {
              'url': 'https://example.com/path?query=1&x=2#frag',
              'ranges': [
                [3, 10, 24],
              ],
            },
          ],
        ),
      );
      expect(
        result.links.single.url,
        'https://example.com/path?query=1&x=2#frag',
      );
    });
  });

  group('异常消息里不出现 URL、stdout 正文', () {
    test('含控制字符的 URL 不出现在 message 里', () {
      const secretUrl = 'https://secret.example.com/token=abc123';
      try {
        parseHyperlinkFields(
          _base(
            links: [
              {
                'url': '$secretUrl\x07',
                'ranges': const [
                  [3, 10, 24],
                ],
              },
            ],
          ),
        );
        fail('本应抛 FormatException 却成功了');
      } on FormatException catch (e) {
        expect(e.message, isNot(contains(secretUrl)));
      }
    });
  });
}
