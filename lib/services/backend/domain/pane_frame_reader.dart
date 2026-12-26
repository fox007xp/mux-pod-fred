/// 窗格显示帧（内容 + 几何 + 标识）的组合领域对象。
///
/// 原先 `PaneContentReader.readPane` 只返回文本内容，尺寸（geometry）
/// 原先由展示层按 backend 分支处理（硬编码 `_backendKind == herdr`、
/// 仅限诊断调试读取 `cachedSnapshot`）。渲染前才将内容与几何信息
/// 将跨 backend 的合成职责集中到 [PaneFrameReader]
/// （Codex 根本设计评审，针对 Bug 1 根治）。
library;

import 'pane_content_reader.dart';
import 'pane_read.dart';

/// 窗格读取请求（合成内容与几何所需的信息）。
///
/// 扩展 [PaneReadRequest]，支持按读取目的解析 geometry
/// 明确表达必需的依赖项。
final class PaneFrameRequest {
  final PaneReadRequest read;
  const PaneFrameRequest(this.read);

  String get paneId => read.paneId;
  PaneReadPurpose get purpose => read.purpose;
}

/// 显示用光标（caret）数据（Phase 4，来自 herdr 光标辅助工具）。
///
/// [x] / [y] 设为可空（计划 L5：可空 snapshot）。
///
/// - `null` = 位置未知。为与合法的 `(0, 0)` 区分而必需。
///   在 helper 返回 `cursor: null`（「光标隐藏」观测）时位置
///   无法得知，因此连同 [visible] == false 一起将 [x] / [y] 置为 null。
/// - 坐标为 0 起始的字符格单位，相对于 [frameWidth] / [frameHeight]（获取时的
///   frame 尺寸）的相对坐标。范围外（超出 frame）的坐标不绘制
///   （防止非法值与过期值误显示）。
///
/// 连接展示层与领域模型（[PaneFrame]）的小型不可变数据对象，
/// 与 backend（tmux / herdr）无关。不支持 caret 的后端为 null。
final class PaneCaret {
  /// 光标 X（从 0 开始的字符格坐标），未知时为 null。
  final int? x;

  /// 光标 Y（从 0 开始的字符格坐标），未知时为 null。
  final int? y;

  /// 光标是否可见（false 表示观测到光标被隐藏）。
  final bool visible;

  /// 相当于 DECSCUSR 的光标形状（u8）。
  final int shape;

  /// 获取时刻的帧宽度（字符格数，用于坐标范围校验）。
  final int frameWidth;

  /// 获取时刻的帧高度（字符格数，用于坐标范围校验）。
  final int frameHeight;

  const PaneCaret({
    this.x,
    this.y,
    this.visible = false,
    this.shape = 0,
    this.frameWidth = 0,
    this.frameHeight = 0,
  });

  /// 光标位置是否已知（用于绘制与首次滚动定位判断）。
  bool get hasPosition => x != null && y != null;

  @override
  String toString() {
    final pos = hasPosition ? '($x,$y)' : 'unknown';
    return 'PaneCaret($pos, visible=$visible, shape=$shape, '
        'frame=${frameWidth}x$frameHeight)';
  }
}

/// helper 返回的单个链接区间（显示格单位、闭区间、0 起始）。
///
/// 表示同一行内的一个连续区间。跨行链接由追踪器拆成每行多个
/// 可拆分为多个 [PaneHyperlinkRange]（herdr helper 的 `hyperlinks`/）
/// `scrollback-links` 的输出契约）。
final class PaneHyperlinkRange {
  /// 行号（从 0 开始，相对于所属帧的坐标系）。
  final int row;

  /// 起始列（显示字符格单位，从 0 开始，含该列）。
  final int startCol;

  /// 结束列（显示字符格单位，从 0 开始，含该列）。
  final int endCol;

  const PaneHyperlinkRange({
    required this.row,
    required this.startCol,
    required this.endCol,
  });

  @override
  String toString() => 'PaneHyperlinkRange(row=$row, $startCol..$endCol)';
}

/// 对应一个 URL 的链接（可拥有多个区间，含跨行与不连续区间）。
///
/// 同一 URL 的多个片段在 helper 侧已合并为一条记录。
final class PaneHyperlink {
  final String url;
  final List<PaneHyperlinkRange> ranges;

  const PaneHyperlink({required this.url, required this.ranges});

  @override
  String toString() => 'PaneHyperlink($url, ${ranges.length} ranges)';
}

/// 一屏可见区域（viewport）的链接读取结果（来自 helper 的 `hyperlinks`
/// herdr OSC 8 超链接实验功能）。
///
/// [rowFingerprints] 以行号（所属帧内 0 起始）映射到 16 位补零
/// 小写 hex 字符串（64 位 FNV-1a，与 helper 的 `rowHashes` 格式一致。仅非空行
/// 携带），用于与正文行对齐。tmux 等后端、未获取到或
/// 功能关闭时为 null（同步体现在 [PaneFrame.hyperlinks] / [MultiplexerPaneSnapshot.hyperlinks] /
/// `TerminalViewData.hyperlinks` 全部为可选）。
final class PaneHyperlinks {
  /// 获取时刻的帧宽度（字符格数，用于尺寸校验）。
  final int frameWidth;

  /// 获取时刻的帧高度（字符格数）。
  final int frameHeight;

  final List<PaneHyperlink> links;

  final Map<int, String> rowFingerprints;

  /// 行是否因 helper 输出量上限被截断（对应 helper 输出的 `truncated`）。
  final bool truncated;

  const PaneHyperlinks({
    required this.frameWidth,
    required this.frameHeight,
    this.links = const [],
    this.rowFingerprints = const {},
    this.truncated = false,
  });

  @override
  String toString() =>
      'PaneHyperlinks(${frameWidth}x$frameHeight, ${links.length} links, '
      'truncated=$truncated)';
}

/// 窗格显示帧（内容与几何信息合成结果）。
final class PaneFrame {
  /// 用于渲染的原始文本（可能包含 ANSI 转义序列）。
  final String content;

  /// 窗格字符格尺寸（未知时为 null，展示层按默认 80x24 处理）。
  final PaneGeometry? geometry;

  /// 光标 X（从 0 开始，未知时为 0）。
  final int cursorX;

  /// 光标 Y（从 0 开始，未知时为 0）。
  final int cursorY;

  /// 模式字符串（如 tmux copy-mode，不支持的后端返回空串）。
  final String paneMode;

  /// 内容是否包含 ANSI 转义序列。
  final bool hasAnsi;

  /// herdr 光标信息（caret）。其它后端或未获取到为 null
  /// （此时回退到旧的 cursorX/cursorY 逻辑）。
  final PaneCaret? caret;

  /// herdr 常规显示的链接信息。其它后端、未获取到或设置关闭时
  /// 时返回 null（不影响已有的 cursorX/cursorY 与 content 契约）。
  final PaneHyperlinks? hyperlinks;

  const PaneFrame({
    required this.content,
    this.geometry,
    this.cursorX = 0,
    this.cursorY = 0,
    this.paneMode = '',
    this.hasAnsi = false,
    this.caret,
    this.hyperlinks,
  });

  /// 转换为通用快照格式（展示层只依赖此抽象）。
  ///
  /// 保持原有 cursorX / cursorY 契约不变，[caret] / [hyperlinks] 作为新增
  /// 仅作为字段透传（不影响现有 tmux 路径和测试）。
  MultiplexerPaneSnapshot toSnapshot() => MultiplexerPaneSnapshot(
    content: content,
    geometry: geometry,
    cursorX: cursorX,
    cursorY: cursorY,
    paneMode: paneMode,
    hasAnsi: hasAnsi,
    caret: caret,
    hyperlinks: hyperlinks,
  );
}

/// 窗格显示帧读取抽象接口。
///
/// 合成内容与 layout（geometry）返回 [PaneFrame]。后端差异
/// （tmux 轮询已带 geometry，而 herdr 需分别获取正文与快照 layout
/// 分开读取的差异）由此抽象层屏蔽，展示层保持与后端无关
/// 使用 [PaneFrame.toSnapshot]。
abstract interface class PaneFrameReader {
  Future<PaneFrame> read(PaneFrameRequest request);
}

/// 根据 pane ID 解析字符格单位的 geometry。
///
/// 几何信息来自不同时刻的快照 layout，结果在极短时间内
/// 属于尽力而为的展示用 geometry，若目标身份（pane ID /
/// snapshot epoch / adapter identity）由读取侧负责核对。
abstract interface class PaneLayoutResolver {
  Future<PaneGeometry?> resolve(String paneId);
}
