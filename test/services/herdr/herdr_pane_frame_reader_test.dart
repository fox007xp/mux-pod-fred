/// herdr_pane_frame_reader.dart 的测试（herdr OSC 8 超链接实验
/// 功能）。
///
/// 注入 [HerdrHyperlinkReader] 的 fake，验证只在 `PaneReadPurpose.live` 读取时
/// 被调用（`PaneReadPurpose.scrollback` 下不被调用）、
/// 以及 best-effort（异常不影响 caret / content / geometry）。
library;

import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_read.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_ssh_client.dart';

/// 注入 [HerdrAdapter.paneRead] 响应的 fake。
class _FakeAdapter extends HerdrAdapter {
  _FakeAdapter() : super(FakeSshClient());

  HerdrPaneContent content = const HerdrPaneContent(
    lines: ['line1'],
    rawText: 'line1',
    hasAnsi: false,
  );

  @override
  Future<HerdrPaneContent> paneRead(
    String paneId, {
    String source = 'recent',
    int? lines,
    bool ansi = false,
    bool viaPersistent = false,
    Duration? timeout,
  }) async => content;
}

/// 返回固定 geometry 的 fake（layout 解析不在本测试范围内）。
class _FakeLayoutResolver implements PaneLayoutResolver {
  PaneGeometry? geometry = const PaneGeometry(width: 100, height: 30);

  @override
  Future<PaneGeometry?> resolve(String paneId) async => geometry;
}

/// [HerdrHyperlinkReader] 的 fake。调用次数、参数、返回值、异常
/// 都可以替换。
class _FakeHyperlinkReader implements HerdrHyperlinkReader {
  int calls = 0;
  final List<String> paneIds = [];
  final List<int> colsSeen = [];
  final List<int> rowsSeen = [];
  PaneHyperlinks? result = const PaneHyperlinks(
    frameWidth: 100,
    frameHeight: 30,
  );
  Object? error;

  @override
  Future<PaneHyperlinks?> read({
    required String paneId,
    required int cols,
    required int rows,
  }) async {
    calls++;
    paneIds.add(paneId);
    colsSeen.add(cols);
    rowsSeen.add(rows);
    final e = error;
    if (e != null) throw e;
    return result;
  }
}

void main() {
  group('常规显示的超链接', () {
    test('仅在 purpose == live 时调用 hyperlinkReader', () async {
      final adapter = _FakeAdapter();
      final layout = _FakeLayoutResolver();
      final hyperlinkReader = _FakeHyperlinkReader();
      final frameReader = HerdrPaneFrameReader(
        adapter,
        layout,
        hyperlinkReader: hyperlinkReader,
      );

      final frame = await frameReader.read(
        const PaneFrameRequest(
          PaneReadRequest(
            paneId: 'w1:p1',
            purpose: PaneReadPurpose.live,
            maxLines: 120,
          ),
        ),
      );

      expect(hyperlinkReader.calls, 1);
      expect(hyperlinkReader.paneIds, ['w1:p1']);
      expect(hyperlinkReader.colsSeen, [100]);
      expect(hyperlinkReader.rowsSeen, [30]);
      expect(frame.hyperlinks, isNotNull);
      expect(frame.hyperlinks!.frameWidth, 100);
    });

    test('purpose == scrollback 时不调用 hyperlinkReader', () async {
      final adapter = _FakeAdapter();
      final layout = _FakeLayoutResolver();
      final hyperlinkReader = _FakeHyperlinkReader();
      final frameReader = HerdrPaneFrameReader(
        adapter,
        layout,
        hyperlinkReader: hyperlinkReader,
      );

      final frame = await frameReader.read(
        const PaneFrameRequest(
          PaneReadRequest(
            paneId: 'w1:p1',
            purpose: PaneReadPurpose.scrollback,
            maxLines: 100000,
          ),
        ),
      );

      expect(hyperlinkReader.calls, 0);
      expect(frame.hyperlinks, isNull);
    });

    test(
      '未注入 hyperlinkReader 时 hyperlinks 保持 null（content/geometry 不受影响）',
      () async {
        final adapter = _FakeAdapter();
        final layout = _FakeLayoutResolver();
        final frameReader = HerdrPaneFrameReader(adapter, layout);

        final frame = await frameReader.read(
          const PaneFrameRequest(
            PaneReadRequest(
              paneId: 'w1:p1',
              purpose: PaneReadPurpose.live,
              maxLines: 120,
            ),
          ),
        );

        expect(frame.hyperlinks, isNull);
        expect(frame.content, 'line1');
      },
    );

    test(
      'hyperlinkReader 抛异常也不影响 content/geometry/caret（best-effort）',
      () async {
        final adapter = _FakeAdapter();
        final layout = _FakeLayoutResolver();
        final hyperlinkReader = _FakeHyperlinkReader()
          ..error = StateError('boom');
        final frameReader = HerdrPaneFrameReader(
          adapter,
          layout,
          hyperlinkReader: hyperlinkReader,
        );

        final frame = await frameReader.read(
          const PaneFrameRequest(
            PaneReadRequest(
              paneId: 'w1:p1',
              purpose: PaneReadPurpose.live,
              maxLines: 120,
            ),
          ),
        );

        expect(frame.hyperlinks, isNull);
        expect(frame.content, 'line1');
        expect(frame.geometry, isNotNull);
      },
    );

    test('geometry 未解析时以默认尺寸（80x24）调用 hyperlinkReader', () async {
      final adapter = _FakeAdapter();
      final layout = _FakeLayoutResolver()..geometry = null;
      final hyperlinkReader = _FakeHyperlinkReader();
      final frameReader = HerdrPaneFrameReader(
        adapter,
        layout,
        hyperlinkReader: hyperlinkReader,
      );

      await frameReader.read(
        const PaneFrameRequest(
          PaneReadRequest(
            paneId: 'w1:p1',
            purpose: PaneReadPurpose.live,
            maxLines: 120,
          ),
        ),
      );

      expect(hyperlinkReader.colsSeen, [80]);
      expect(hyperlinkReader.rowsSeen, [24]);
    });

    test('geometry.width 小于 80 时抬到 80 再调用 hyperlinkReader'
        '（套用与 caret 的 _fetchCaret 相同的下限）', () async {
      final adapter = _FakeAdapter();
      final layout = _FakeLayoutResolver()
        ..geometry = const PaneGeometry(width: 54, height: 30);
      final hyperlinkReader = _FakeHyperlinkReader();
      final frameReader = HerdrPaneFrameReader(
        adapter,
        layout,
        hyperlinkReader: hyperlinkReader,
      );

      await frameReader.read(
        const PaneFrameRequest(
          PaneReadRequest(
            paneId: 'w1:p1',
            purpose: PaneReadPurpose.live,
            maxLines: 120,
          ),
        ),
      );

      expect(hyperlinkReader.colsSeen, [80]);
    });

    test('geometry 的 width 与 height 都为 0 时不调用 hyperlinkReader'
        '（v0.7.5 中 client 从未 attach 期间 rect/area 为'
        '0x0）', () async {
      final adapter = _FakeAdapter();
      final layout = _FakeLayoutResolver()
        ..geometry = const PaneGeometry(width: 0, height: 0);
      final hyperlinkReader = _FakeHyperlinkReader();
      final frameReader = HerdrPaneFrameReader(
        adapter,
        layout,
        hyperlinkReader: hyperlinkReader,
      );

      await frameReader.read(
        const PaneFrameRequest(
          PaneReadRequest(
            paneId: 'w1:p1',
            purpose: PaneReadPurpose.live,
            maxLines: 120,
          ),
        ),
      );

      expect(
        hyperlinkReader.calls,
        0,
        reason: '0x0 的 geometry 下不应调用 helper（不被下限套用掩盖）',
      );
    });
  });
}
