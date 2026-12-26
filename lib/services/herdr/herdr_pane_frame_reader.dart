// inventory: HERDR-FRAME-000
/// herdr 的 pane 显示帧合成（content + layout）。
///
/// 实现 [PaneFrameReader]，把 `HerdrAdapter.paneRead`（content）与
/// [HerdrPaneLayoutResolver]（layout geometry）合成为 [PaneFrame]
/// 返回。用于消除显示层的 backend 分支（直接写 `_backendKind == herdr`、
/// 把诊断专用的 `cachedSnapshot` 用于显示）的根治方案（Codex 评审、bug1）。
library;

import 'dart:math' as math;

import '../backend/domain/pane_content_reader.dart';
import '../backend/domain/pane_frame_reader.dart';
import '../backend/domain/pane_read.dart';
import 'caret/herdr_caret_snapshot_reader.dart';
import 'herdr_adapter.dart';
import 'herdr_snapshot_cache.dart';
import 'hyperlink/herdr_hyperlink_reader.dart';

/// geometry 未解析时的默认 frame 尺寸（spec.md:75，沿用旧规格的 80x24）。
const int _kDefaultCaretCols = 80;

/// 请求 caret 时的最小列数（避免行尾光标变成 cursor:null。参见上面的
/// 注释）。
const int _kMinCaretCols = 80;
const int _kDefaultCaretRows = 24;

/// herdr 的 pane 显示帧合成（content + layout + caret）。
///
/// 实现 [PaneFrameReader]，把 `HerdrAdapter.paneRead`（content）与
/// [HerdrPaneLayoutResolver]（layout geometry）合成为 [PaneFrame]
/// 返回。用于消除显示层的 backend 分支（直接写 `_backendKind == herdr`、
/// 把诊断专用的 `cachedSnapshot` 用于显示）的根治方案（Codex 评审、bug1）。
///
/// Phase 4：[caretReader] 非 null 时合成 [PaneCaret]。caret 获取
/// 失败（null、异常）不影响 content / geometry，只放弃 caret
/// （best-effort。不阻塞正常的 pane 显示与输入）。

/// herdr 的 pane 显示帧合成。
class HerdrPaneFrameReader implements PaneFrameReader {
  final HerdrAdapter _adapter;
  final PaneLayoutResolver _layoutResolver;
  final HerdrCaretSnapshotReader? _caretReader;
  final HerdrHyperlinkReader? _hyperlinkReader;

  HerdrPaneFrameReader(
    this._adapter,
    this._layoutResolver, {
    HerdrCaretSnapshotReader? caretReader,
    HerdrHyperlinkReader? hyperlinkReader,
  }) : _caretReader = caretReader,
       _hyperlinkReader = hyperlinkReader;

  @override
  Future<PaneFrame> read(PaneFrameRequest request) async {
    // content 与 layout 来自不同时刻。用 pane ID / epoch / adapter identity
    // 比对后再合成（在合成层而不是 display 层吸收 backend 差异）。
    final content = await _adapter.paneRead(
      request.paneId,
      source: 'recent',
      lines: request.read.maxLines,
      ansi: true,
      viaPersistent: request.purpose == PaneReadPurpose.live,
    );
    // geometry 解析失败不阻塞显示（回退到默认 80x24）。
    PaneGeometry? geometry;
    try {
      geometry = await _layoutResolver.resolve(request.paneId);
    } catch (_) {
      geometry = null;
    }

    // 光标 snapshot 与超链接是彼此独立的
    // best-effort 获取（任一失败、环境不支持、设置关闭、reader 未注入
    // 都各自保持 null，与 geometry 失败也互不相关）。两者都要执行 helper，
    // 最长可能各耗一个 timeout（默认 1000ms），所以不用串行 await，
    // 而是用相当于 `Future.wait` 的方式（record 的 `.wait`）并行获取，
    // 以压低显示延迟。
    final (caret, hyperlinks) = await (
      _fetchCaret(request.paneId, geometry),
      _fetchHyperlinks(request.paneId, request.purpose, geometry),
    ).wait;

    return PaneFrame(
      content: content.rawText,
      geometry: geometry,
      hasAnsi: content.hasAnsi,
      caret: caret,
      hyperlinks: hyperlinks,
    );
  }

  /// 获取光标 snapshot（best-effort。失败、不支持、reader 未
  /// 注入时为 null）。
  ///
  /// cols 以「80 为下限」请求（实测：若沿用 autoFit 缩小后的 pane rect
  /// （如 27x23），herdr 会按 27 列 frame 渲染，
  /// 提示符行尾的光标与 frame 宽度相同（x == frameWidth），
  /// 于是返回 cursor:null（观测为不可见）。终端实际宽度通常在 80 列以上，
  /// 所以小于 80 的 geometry 会先拉高到 80 再请求。rows 用
  /// geometry 的值，没有时用默认 24（frame 取末尾 rows 行）。
  Future<PaneCaret?> _fetchCaret(String paneId, PaneGeometry? geometry) async {
    final caretReader = _caretReader;
    if (caretReader == null) return null;
    final cols = math.max(
      geometry?.width ?? _kDefaultCaretCols,
      _kMinCaretCols,
    );
    final rows = geometry?.height ?? _kDefaultCaretRows;
    try {
      final snapshot = await caretReader.read(
        paneId: paneId,
        cols: cols,
        rows: rows,
      );
      // 把观测到的 `cursor: null`（visible == false、位置未知）也正确
      // 转换成 PaneCaret（x/y=null、visible=false）。
      if (snapshot == null) return null;
      return PaneCaret(
        x: snapshot.x,
        y: snapshot.y,
        visible: snapshot.visible,
        shape: snapshot.shape,
        frameWidth: snapshot.frameWidth,
        frameHeight: snapshot.frameHeight,
      );
    } catch (_) {
      // 只放弃 caret（不影响 content / geometry）。
      return null;
    }
  }

  /// 获取普通显示下的超链接（herdr OSC 8 超链接实验
  /// 功能。best-effort。获取失败、环境不支持、设置关闭、reader 未
  /// 注入时为 null。`PaneReadPurpose.scrollback` 的读取不执行）。
  Future<PaneHyperlinks?> _fetchHyperlinks(
    String paneId,
    PaneReadPurpose purpose,
    PaneGeometry? geometry,
  ) async {
    final hyperlinkReader = _hyperlinkReader;
    if (hyperlinkReader == null || purpose != PaneReadPurpose.live) {
      return null;
    }
    // v0.7.5 在 client 从未 attach 过期间，snapshot 的
    // rect/area 都是 0。若在尺寸为 0 的情况下
    // 调用 helper，cols/rows 会与实际不符（套用下限会把 0 掩盖成 80），
    // 所以要在套用下限之前先判 0，不调用。
    if (geometry != null && (geometry.width == 0 || geometry.height == 0)) {
      return null;
    }
    // 由于 --api-socket 优先取实际 pty 尺寸，80 的下限只在 helper
    // 读不到实际尺寸、fail-open 回退时才生效
    // （套用与 _fetchCaret 相同的下限。reconciler 只做 frameWidth<=0 的
    // sanity 检查，不看是否与请求宽度一致。
    // 参见 herdr_hyperlink_reconciler.dart）。
    final hCols = math.max(
      geometry?.width ?? _kDefaultCaretCols,
      _kMinCaretCols,
    );
    final hRows = geometry?.height ?? _kDefaultCaretRows;
    try {
      return await hyperlinkReader.read(
        paneId: paneId,
        cols: hCols,
        rows: hRows,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 从 snapshot cache（唯一的 read chokepoint，A5）解析 pane 的 geometry。
///
/// [HerdrSnapshotCache.get] 遵守 TTL / single-flight / epoch 契约，
/// 所以用 [get] 而不是诊断用的 `cachedSnapshot`。zoom 时 pane rect 仍是
/// 未 zoom 的值（见 herdr_models.dart），因此返回 layout.area（整个 tab 区域）。
class HerdrPaneLayoutResolver implements PaneLayoutResolver {
  final HerdrSnapshotCache _cache;

  HerdrPaneLayoutResolver(this._cache);

  @override
  Future<PaneGeometry?> resolve(String paneId) async {
    final snapshot = await _cache.get();
    for (final layout in snapshot.layouts) {
      final rect = layout.rectFor(paneId);
      if (rect != null) {
        final size = layout.zoomed ? layout.area : rect;
        return PaneGeometry(width: size.width, height: size.height);
      }
    }
    return null;
  }
}
