/// 滚动模式的链接缓存。
///
/// 持有 4 份状态:
/// - 快照的 identity（[identity] 与 [generation]。
///   与 `TerminalScrollFollowController.onViewportSettled` 的
///   `snapshotIdentity` 形式相同。[identity] 是用 `==`（值相等）比较的
///   对象，[generation] 是表示其世代的整数。只比较 generation 的话，
///   在重建 controller 或重连之后编号可能偶然相同，
///   存在冲突的余地，因此两者都保留）。
///   [identity] 的实体（`HerdrTargetIdentity`，见 `herdr_types.dart`）是
///   `({HerdrSnapshotCache cache, int epoch, String? paneId})` 这个 record，
///   而 `HerdrController.captureIdentity()` 每次调用都会创建新的
///   record 实例（即使内容相同，`identical` 也为 `false`）。
///   若用 `identical` 比较，生产环境会恒定不一致，缓存每次
///   被丢弃，世代守卫也会恒定不一致
///   （与 `HerdrController.isCurrentIdentity` 统一为同样的「值相等」基准）。
/// - 快照行号 → 链接范围的对应关系（[linksByBodyLine]）
/// - 已获取的窗口（[hasFetched]）。`offsetFromBottom` 的集合。
///   已获取的范围不再重复获取）
/// - 最近采用的整列差值 k（[lastK]。用于下次窗口计算的估算）
/// - 最近的 helper 结果实际使用的 frame 行数（[lastFrameRows]。
///   由于 helper 现在优先使用实际 pty 尺寸，因此用作下次
///   窗口平铺（`HerdrScrollbackLinkReader._computeOffsets` 中的 R）
///   最可靠的估算值）
///
/// 不放在 `TerminalViewData` 里，而是作为画面状态持有（不持久化）。
/// 快照替换（[identity] 或 [generation] 变化）以及
/// 结束滚动模式（[clear]）时丢弃内容。
///
/// [revision]: 内容每实际变化一次就递增的内部计数器。
/// `applyWindowResult` 只改写 [linksByBodyLine] 而不改 [generation]，
/// 因此显示侧（`AnsiTextView`）如果只用「generation」
/// 作为 memo 键，同一 generation 内新获取的
/// 链接就不会反映到显示上。显示侧应使用 `(identity, generation,
/// revision)` 作为 memo 键。重复应用相同结果，或调用没有实际变化的
/// resetIfNeeded/clear 时不递增（避免不必要的重算）。
///
/// 不 throw（读写都不抛异常）。
library;

import 'herdr_hyperlink_alignment.dart' show HerdrHyperlinkRange;

final class ScrollbackLinkCache {
  Object? _identity;
  int? _generation;
  final Map<int, List<HerdrHyperlinkRange>> _linksByBodyLine = {};
  final Set<int> _fetchedOffsets = {};
  int? _lastK;
  int? _lastFrameRows;
  int _revision = 0;

  /// 当前持有的快照 identity（未持有时为 `null`）。
  /// 用 `==`（值相等）比较（与显示侧的世代守卫一致）。
  Object? get identity => _identity;

  /// 当前持有的快照 generation（未持有时为 `null`）。
  int? get generation => _generation;

  /// 正文行号 → 链接范围的对应关系（可直接传给 [overlayHerdrHyperlinks]
  /// 的 `linksByLine`。unmodifiable view）。
  Map<int, List<HerdrHyperlinkRange>> get linksByBodyLine =>
      Map.unmodifiable(_linksByBodyLine);

  /// 最近采用的整列差值 k（未获取时为 `null`）。
  int? get lastK => _lastK;

  /// 最近的 helper 结果实际使用的 frame 行数（未获取时为 `null`。
  /// 由于 helper 优先使用实际 pty 尺寸，因此用作下次窗口平铺
  /// 最可靠的估算值）。
  int? get lastFrameRows => _lastFrameRows;

  /// 内容每实际变化一次就递增的计数器（显示侧的 memo 键）。
  /// 只在 `resetIfNeeded`（确实发生切换时）、`applyWindowResult`（确实
  /// 应用时）、`clear`（确实有内容时）时递增。
  int get revision => _revision;

  /// 若 [identity] 与 [generation] 的快照和当前持有的不同，
  /// 则丢弃内容并切换（两者都一致则不做任何事，幂等）。
  void resetIfNeeded({required Object? identity, required int generation}) {
    if (_identity == identity && _generation == generation) return;
    _identity = identity;
    _generation = generation;
    _linksByBodyLine.clear();
    _fetchedOffsets.clear();
    _lastK = null;
    _lastFrameRows = null;
    _revision++;
  }

  /// [offsetFromBottom] 的窗口是否已获取（用于判断已获取的范围
  /// 不再重复获取）。
  bool hasFetched(int offsetFromBottom) =>
      _fetchedOffsets.contains(offsetFromBottom);

  /// 合并 [generation] 窗口的获取结果。
  ///
  /// 调用时刻的 [generation] 与当前持有的不同，
  /// 则视为快照替换之后才到达的结果并忽略
  /// （不吸收已丢弃世代的结果。假定调用方的 reader
  /// 会与 identity 校验一起使用）。
  ///
  /// [revision] 只在内容实际变化时递增（相同 offset、
  /// 相同内容重复应用时不递增）。
  ///
  /// [frameRows] 是获取窗口时 helper 实际使用的 frame 行数
  /// （[lastFrameRows]。只在为正值时更新。0 以下或 `null`
  /// 视为「这次没弄清楚」，保留上次的值）。
  ///
  /// [truncated] 为 true 的窗口不标记为已获取（[hasFetched]）。
  void applyWindowResult({
    required int generation,
    required int offsetFromBottom,
    required Map<int, List<HerdrHyperlinkRange>> linksByBodyLine,
    int? k,
    int? frameRows,
    bool truncated = false,
  }) {
    if (_generation != generation) return;

    // truncated 的窗口（helper 拒绝绘制内容的窗口，或因输出量上限
    // 而装不下的窗口）不标记为已获取。下次停下时仍作为
    // 重新获取的对象（频率受 reader 起始间隔限制）。
    var changed = truncated ? false : _fetchedOffsets.add(offsetFromBottom);

    linksByBodyLine.forEach((line, ranges) {
      final existing = _linksByBodyLine[line];
      if (existing == null || !_rangesEqual(existing, ranges)) {
        _linksByBodyLine[line] = ranges;
        changed = true;
      }
    });

    if (k != null && k != _lastK) {
      _lastK = k;
      changed = true;
    }

    if (frameRows != null && frameRows > 0 && frameRows != _lastFrameRows) {
      _lastFrameRows = frameRows;
      changed = true;
    }

    if (changed) _revision++;
  }

  /// 丢弃全部内容（结束滚动模式时）。
  void clear() {
    final hadState =
        _identity != null ||
        _generation != null ||
        _linksByBodyLine.isNotEmpty ||
        _lastK != null ||
        _lastFrameRows != null;
    _identity = null;
    _generation = null;
    _linksByBodyLine.clear();
    _fetchedOffsets.clear();
    _lastK = null;
    _lastFrameRows = null;
    if (hadState) _revision++;
  }

  static bool _rangesEqual(
    List<HerdrHyperlinkRange> a,
    List<HerdrHyperlinkRange> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
