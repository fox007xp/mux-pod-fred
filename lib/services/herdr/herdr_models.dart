// inventory: HERDR-MODELS-000
/// herdr DTO（展示 + mutation 响应用）。
///
/// ID 形式：workspace=`wN` / tab=`wN:tN` / pane=`wN:tN:pN`（G4 实测）。
/// mutation 支持（send-text / send-keys / focus / split / close / zoom /
/// resize / rename / tab、workspace CRUD 等）已实现并公开
/// （G6 约定#3 修订、Q-01：放开全部 mutation 的一次发布）。
library;

// inventory: HERDR-MODELS-STATUS-001
/// `herdr status --json` 的结果。
class HerdrStatus {
  /// CLI（client）的版本。
  final String? clientVersion;

  /// CLI（client）的 protocol 编号。
  final int clientProtocol;

  /// 服务端版本。
  final String? serverVersion;

  /// 服务端 protocol 编号。
  final int serverProtocol;

  /// 服务端状态字符串（"running" 等）。
  final String? serverStatus;

  /// 服务端是否在运行。
  final bool running;

  /// client/server 是否兼容。
  final bool compatible;

  /// 服务端 socket 路径。
  final String? socket;

  const HerdrStatus({
    this.clientVersion,
    this.clientProtocol = 0,
    this.serverVersion,
    this.serverProtocol = 0,
    this.serverStatus,
    this.running = false,
    this.compatible = false,
    this.socket,
  });
}

// inventory: HERDR-MODELS-WS-001
/// herdr workspace（相当于 tmux session）。
class HerdrWorkspace {
  /// workspace ID（例如 "w1"）。
  final String id;

  /// 显示标签（例如 "lab-ws1"）。
  final String label;

  /// 从 1 开始的编号。
  final int number;

  /// 是否处于焦点。
  final bool focused;

  /// agent 状态（"unknown" 等）。
  final String agentStatus;

  /// 下属 pane 数。
  final int paneCount;

  /// 下属 tab 数。
  final int tabCount;

  /// 活动的 tab ID（例如 "w1:t1"）。
  final String? activeTabId;

  const HerdrWorkspace({
    required this.id,
    required this.label,
    this.number = 0,
    this.focused = false,
    this.agentStatus = 'unknown',
    this.paneCount = 0,
    this.tabCount = 0,
    this.activeTabId,
  });
}

// inventory: HERDR-MODELS-TAB-001
/// herdr tab（相当于 tmux window）。
class HerdrTab {
  /// tab ID（例如 "w1:t1"）。
  final String id;

  /// 所属 workspace ID（例如 "w1"）。
  final String workspaceId;

  /// 显示标签（snapshot 中是编号字符串，如 "1"）。
  final String? label;

  /// 从 1 开始的编号。
  final int number;

  /// 是否处于焦点。
  final bool focused;

  /// agent 状态（"unknown" 等）。
  final String agentStatus;

  /// 下属 pane 数。
  final int paneCount;

  const HerdrTab({
    required this.id,
    required this.workspaceId,
    this.label,
    this.number = 0,
    this.focused = false,
    this.agentStatus = 'unknown',
    this.paneCount = 0,
  });
}

// inventory: HERDR-MODELS-PANE-001
/// herdr pane（相当于 tmux pane）。
class HerdrPane {
  /// pane ID（例如 "w1:p1"）。
  final String id;

  /// 所属 workspace ID（例如 "w1"）。
  final String workspaceId;

  /// 所属 tab ID（例如 "w1:t1"）。
  final String tabId;

  /// 是否处于焦点。
  final bool focused;

  /// agent 状态（"unknown" 等）。
  final String agentStatus;

  /// 进程的当前目录。
  final String? cwd;

  /// 前台进程的当前目录。
  final String? foregroundCwd;

  /// 内容修订号（layout 用。内容变化不会递增，不能用于冲突检测）。
  final int revision;

  /// 内部终端 ID。
  final String? terminalId;

  /// pane 的 viewport 行数（`scroll.viewport_rows`。herdr OSC 8 超链接
  /// 实验功能）。
  ///
  /// `scroll` 键缺失、`viewport_rows` 缺失、类型非法（非整数）
  /// 任一情况都返回 null（缺失值。不抛异常、只作为回退
  /// 使用。值 0 不算缺失，按「0」处理，与 null 区分）。
  final int? viewportRows;

  const HerdrPane({
    required this.id,
    required this.workspaceId,
    required this.tabId,
    this.focused = false,
    this.agentStatus = 'unknown',
    this.cwd,
    this.foregroundCwd,
    this.revision = 0,
    this.terminalId,
    this.viewportRows,
  });
}

// inventory: HERDR-MODELS-RECT-001
/// 矩形（绝对坐标）。
///
/// layout 的 `area` / pane 的 `rect` / split 的 `rect` 共用。坐标与尺寸
/// 以字符单元格为单位（T0 实测⑥）。
class HerdrRect {
  /// 左边缘 X（从 0 开始）。
  final int x;

  /// 上边缘 Y（从 0 开始）。
  final int y;

  /// 宽度（字符单元格数）。
  final int width;

  /// 高度（字符单元格数）。
  final int height;

  const HerdrRect({this.x = 0, this.y = 0, this.width = 0, this.height = 0});
}

// inventory: HERDR-MODELS-LAYOUT-PANE-001
/// layout 中的 pane 条目。
class HerdrLayoutPane {
  /// pane ID（例如 "w1:p1"）。
  final String paneId;

  /// 是否处于焦点。
  final bool focused;

  /// 显示区域（绝对坐标）。
  final HerdrRect rect;

  const HerdrLayoutPane({
    required this.paneId,
    this.focused = false,
    this.rect = const HerdrRect(),
  });
}

// inventory: HERDR-MODELS-LAYOUT-SPLIT-001
/// layout 中的 split 节点。
class HerdrLayoutSplit {
  /// 分割方向（`'right'` / `'down'`）。
  final String direction;

  /// split ID（例如 "split_0_root" / "split_1_0"）。
  final String id;

  /// 分割比例（0.0-1.0，保持浮点原值）。
  final double ratio;

  /// 分割区域（绝对坐标）。
  final HerdrRect rect;

  const HerdrLayoutSplit({
    required this.direction,
    required this.id,
    this.ratio = 0,
    this.rect = const HerdrRect(),
  });
}

// inventory: HERDR-MODELS-LAYOUT-001
/// 以 tab 为单位的布局。
///
/// `herdr api snapshot` 的 `layouts[]`，与 resize/zoom/focus/edges 的 mutation
/// 响应里的 `layout` 都会出现（T0 实测⑥）。zoom on 时 `zoomed` 为 true，
/// 但 pane 的 `rect` 本身仍是非 zoom 时的值（T0 实测 6-b）。
class HerdrLayout {
  /// 整个 tab 的显示区域。
  final HerdrRect area;

  /// 该 tab 的焦点 pane ID。
  final String? focusedPaneId;

  /// pane 列表（各 pane 的绝对坐标 rect）。
  final List<HerdrLayoutPane> panes;

  /// split 树。
  final List<HerdrLayoutSplit> splits;

  /// 所属 tab ID（例如 "w1:t1"）。
  final String? tabId;

  /// 所属 workspace ID（例如 "w1"）。
  final String? workspaceId;

  /// zoom 状态。
  final bool zoomed;

  const HerdrLayout({
    this.area = const HerdrRect(),
    this.focusedPaneId,
    this.panes = const [],
    this.splits = const [],
    this.tabId,
    this.workspaceId,
    this.zoomed = false,
  });

  // inventory: HERDR-MODELS-LAYOUT-002
  /// [paneId] 的显示区域（没有则为 null）。
  HerdrRect? rectFor(String paneId) {
    for (final pane in panes) {
      if (pane.paneId == paneId) return pane.rect;
    }
    return null;
  }
}

// inventory: HERDR-MODELS-SNAPSHOT-001
/// `herdr api snapshot` 的结果（全层级）。
class HerdrSnapshot {
  /// protocol 编号（17 及以上才受支持）。
  final int protocol;

  /// herdr 版本（例如 "0.7.5"）。
  final String version;

  /// 处于焦点的 workspace ID。
  final String? focusedWorkspaceId;

  /// 处于焦点的 tab ID。
  final String? focusedTabId;

  /// 处于焦点的 pane ID。
  final String? focusedPaneId;

  /// workspace 列表。
  final List<HerdrWorkspace> workspaces;

  /// tab 列表。
  final List<HerdrTab> tabs;

  /// pane 列表。
  final List<HerdrPane> panes;

  /// 以 tab 为单位的布局列表。
  final List<HerdrLayout> layouts;

  const HerdrSnapshot({
    this.protocol = 0,
    this.version = '',
    this.focusedWorkspaceId,
    this.focusedTabId,
    this.focusedPaneId,
    this.workspaces = const [],
    this.tabs = const [],
    this.panes = const [],
    this.layouts = const [],
  });

  // inventory: HERDR-MODELS-SNAPSHOT-002
  /// 返回属于 [workspace] 的 tab。
  List<HerdrTab> tabsFor(HerdrWorkspace workspace) =>
      tabs.where((t) => t.workspaceId == workspace.id).toList();

  // inventory: HERDR-MODELS-SNAPSHOT-003
  /// 返回属于 [tab] 的 pane。
  List<HerdrPane> panesFor(HerdrTab tab) =>
      panes.where((p) => p.tabId == tab.id).toList();

  /// [id] 对应的 pane（没有则为 null）。与 [HerdrLayout.rectFor] 对称
  /// （herdr OSC 8 超链接实验功能、读取 viewport_rows 用）。
  HerdrPane? paneFor(String id) {
    for (final pane in panes) {
      if (pane.id == id) return pane;
    }
    return null;
  }
}

// inventory: HERDR-MODELS-PANE-CONTENT-001
/// `herdr pane read` 的结果。
///
/// 输出是纯文本（`--source visible|recent`）或带 ANSI 转义
/// （`--raw`）两种形式，都同时保留分行结果和原始字符串。
class HerdrPaneContent {
  /// 每行的内容（已去掉末尾换行）。
  final List<String> lines;

  /// 原始文本（可能含 ANSI 转义）。
  final String rawText;

  /// 是否包含 ANSI 转义。
  final bool hasAnsi;

  const HerdrPaneContent({
    required this.lines,
    required this.rawText,
    this.hasAnsi = false,
  });

  /// 是否为空。
  bool get isEmpty =>
      lines.isEmpty || lines.every((line) => line.trim().isEmpty);

  @override
  String toString() =>
      'HerdrPaneContent(${lines.length} lines, ansi: $hasAnsi)';
}
