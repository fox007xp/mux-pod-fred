/// herdr caret / 链接读取合成工厂（[HerdrCaretComposer]）所需外部依赖
/// 的抽象（[HerdrCaretHost]），及其面向 controller 的回调实现
/// （[HerdrCaretHostImpl]）。
library;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../../services/herdr/herdr_adapter.dart';
import '../../../services/herdr/herdr_models.dart';
import '../../../services/herdr/herdr_pane_frame_reader.dart';
import '../../../services/herdr/herdr_snapshot_cache.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import '../../../services/herdr/hyperlink/scrollback_link_cache.dart';

/// 合成工厂要求的外部依赖（由 root 提供）。
///
/// 抽象化创建 caret / frame reader 所需的 herdr state（cache / adapter / reader /
/// status）以及与画面侧落点（frameReader、view caret）的连接。
abstract interface class HerdrCaretHost {
  WidgetRef get ref;

  bool get isMounted;

  bool get isDisposed;

  MultiplexerBackendKind get backendKind;

  HerdrAdapter? get frameAdapter;

  HerdrSnapshotCache? get snapshotCache;

  /// 测试注入用 reader（`TerminalScreen.herdrCaretReader`）。
  HerdrCaretSnapshotReader? get injectedReader;

  /// 测试注入用 hyperlink reader（`TerminalScreen.herdrHyperlinkReader`，
  /// herdr OSC 8 超链接实验功能），与 [injectedReader] 走同一
  /// 注入路径（正式运行时为 null）。
  HerdrHyperlinkReader? get injectedHyperlinkReader;

  HerdrCaretSnapshotReader? get caretReader;

  set caretReader(HerdrCaretSnapshotReader? value);

  HerdrStatus? get caretStatus;

  set caretStatus(HerdrStatus? value);

  /// 普通显示模式的超链接 reader（herdr OSC 8 超链接实验功能）。
  HerdrHyperlinkReader? get hyperlinkReader;

  set hyperlinkReader(HerdrHyperlinkReader? value);

  /// 将构建好的 frame reader 应用到轮询循环（session 侧）。
  void setFrameReader(HerdrPaneFrameReader reader);

  /// 切换到 OFF 或发生切换时清除 view 的 caret（session 侧）。
  void clearViewCaret();

  /// 当前显示目标的 pane ID（直接委托给 `HerdrController.paneId`）。
  String? get currentPaneId;

  /// 滚动模式的链接缓存。
  ScrollbackLinkCache? get scrollbackLinkCache;

  set scrollbackLinkCache(ScrollbackLinkCache? value);

  /// 滚动模式的链接读取。
  HerdrScrollbackLinkReader? get scrollbackLinkReader;

  set scrollbackLinkReader(HerdrScrollbackLinkReader? value);

  /// 测试注入用 scrollback-links helper runner（`TerminalScreen.
  /// herdrScrollbackLinkHelperRunner`），与 [injectedReader] 走同一
  /// 路径（正式运行时为 null）。
  HerdrScrollbackLinkHelperRunner? get injectedScrollbackLinkHelperRunner;

  /// 滚动模式当前的正文行（纯文本）。
  List<String> Function() get bodyLinesFor;

  /// 是否不在后台。
  bool Function() get isActive;

  /// 滚动模式链接获取结果更新时的重绘通知。
  void Function() get notifyScrollbackLinksUpdated;

  /// 当前滚动模式的快照 identity。
  ({Object? identity, int generation})? Function() get currentSnapshotIdentity;

  /// 当前是否处于 select 模式（herdr OSC 8 超链接实验功能）。
  /// 在 [HerdrCaretComposer.setupScrollbackLinkReader] 加载 manifest
  /// （await 中）期间到达的 viewport 确定事件，会因 reader 尚未赋值而被
  /// `_host.scrollbackLinkReader?.` 丢弃。在 reader 赋值完成后通过
  /// [HerdrCaretComposer.onScrollbackLinkReaderAssigned] 补发一次时，
  /// 用它来确认模式是否已改变（退出了 select、引擎重建先执行了
  /// resetTerminalMode 等）。
  bool Function() get isSelectModeActive;

  /// [HerdrScrollbackLinkReader] 的时钟（默认 `DateTime.now`）。
  /// 原样传入 `env.clock`（`TerminalScreen.herdrCacheClock`，与既有
  /// [HerdrSnapshotCache] 相同的测试注入路径）。避免测试时
  /// 真实时间（`DateTime.now()`）与 `flutter test` 的虚拟时钟
  /// （`tester.pump` 推进的 Timer 时钟）不一致，导致
  /// `HerdrScrollbackLinkReader` 的 2 秒最小间隔（[HerdrScrollbackLinkReader.
  /// minInterval]）在真实时间侧永远不满足、第二次及以后的
  /// 往返无论怎么 `pump` 都不会触发的故障。
  DateTime Function()? get scrollbackLinkClock;
}

/// [HerdrCaretHost] 的回调实现（由 controller 组装，避免循环引用）。
class HerdrCaretHostImpl implements HerdrCaretHost {
  HerdrCaretHostImpl({
    required this.ref,
    required bool Function() isMounted,
    required bool Function() isDisposed,
    required MultiplexerBackendKind Function() backendKind,
    required HerdrAdapter? Function() frameAdapter,
    required HerdrSnapshotCache? Function() snapshotCache,
    required HerdrCaretSnapshotReader? Function() injectedReader,
    required HerdrHyperlinkReader? Function() injectedHyperlinkReader,
    required HerdrCaretSnapshotReader? Function() caretReader,
    required void Function(HerdrCaretSnapshotReader? value) setCaretReader,
    required HerdrStatus? Function() caretStatus,
    required void Function(HerdrStatus? value) setCaretStatus,
    required HerdrHyperlinkReader? Function() hyperlinkReader,
    required void Function(HerdrHyperlinkReader? value) setHyperlinkReader,
    required void Function(HerdrPaneFrameReader reader) onFrameReader,
    required VoidCallback onClearViewCaret,
    required String? Function() currentPaneId,
    required ScrollbackLinkCache? Function() scrollbackLinkCache,
    required void Function(ScrollbackLinkCache? value) setScrollbackLinkCache,
    required HerdrScrollbackLinkReader? Function() scrollbackLinkReader,
    required void Function(HerdrScrollbackLinkReader? value)
    setScrollbackLinkReader,
    required HerdrScrollbackLinkHelperRunner? Function()
    injectedScrollbackLinkHelperRunner,
    required List<String> Function() bodyLinesFor,
    required bool Function() isActive,
    required bool Function() isSelectModeActive,
    required void Function() notifyScrollbackLinksUpdated,
    required ({Object? identity, int generation})? Function()
    currentSnapshotIdentity,
    this.scrollbackLinkClock,
  }) : _isMounted = isMounted,
       _isDisposed = isDisposed,
       _backendKind = backendKind,
       _frameAdapter = frameAdapter,
       _snapshotCache = snapshotCache,
       _injectedReader = injectedReader,
       _injectedHyperlinkReader = injectedHyperlinkReader,
       _caretReader = caretReader,
       _setCaretReader = setCaretReader,
       _caretStatus = caretStatus,
       _currentPaneId = currentPaneId,
       _scrollbackLinkCache = scrollbackLinkCache,
       _setScrollbackLinkCache = setScrollbackLinkCache,
       _scrollbackLinkReader = scrollbackLinkReader,
       _setScrollbackLinkReader = setScrollbackLinkReader,
       _injectedScrollbackLinkHelperRunner = injectedScrollbackLinkHelperRunner,
       _bodyLinesFor = bodyLinesFor,
       _isActive = isActive,
       _isSelectModeActive = isSelectModeActive,
       _notifyScrollbackLinksUpdated = notifyScrollbackLinksUpdated,
       _currentSnapshotIdentity = currentSnapshotIdentity,
       _setCaretStatus = setCaretStatus,
       _hyperlinkReader = hyperlinkReader,
       _setHyperlinkReader = setHyperlinkReader,
       _onFrameReader = onFrameReader,
       _onClearViewCaret = onClearViewCaret;

  @override
  final WidgetRef ref;

  @override
  final DateTime Function()? scrollbackLinkClock;

  final bool Function() _isMounted;
  final bool Function() _isDisposed;
  final MultiplexerBackendKind Function() _backendKind;
  final HerdrAdapter? Function() _frameAdapter;
  final HerdrSnapshotCache? Function() _snapshotCache;
  final HerdrCaretSnapshotReader? Function() _injectedReader;
  final HerdrHyperlinkReader? Function() _injectedHyperlinkReader;
  final HerdrCaretSnapshotReader? Function() _caretReader;
  final void Function(HerdrCaretSnapshotReader? value) _setCaretReader;
  final HerdrStatus? Function() _caretStatus;
  final void Function(HerdrStatus? value) _setCaretStatus;
  final HerdrHyperlinkReader? Function() _hyperlinkReader;
  final void Function(HerdrHyperlinkReader? value) _setHyperlinkReader;
  final void Function(HerdrPaneFrameReader reader) _onFrameReader;
  final VoidCallback _onClearViewCaret;
  final String? Function() _currentPaneId;
  final ScrollbackLinkCache? Function() _scrollbackLinkCache;
  final void Function(ScrollbackLinkCache? value) _setScrollbackLinkCache;
  final HerdrScrollbackLinkReader? Function() _scrollbackLinkReader;
  final void Function(HerdrScrollbackLinkReader? value)
  _setScrollbackLinkReader;
  final HerdrScrollbackLinkHelperRunner? Function()
  _injectedScrollbackLinkHelperRunner;
  final List<String> Function() _bodyLinesFor;
  final bool Function() _isActive;
  final bool Function() _isSelectModeActive;
  final void Function() _notifyScrollbackLinksUpdated;
  final ({Object? identity, int generation})? Function()
  _currentSnapshotIdentity;

  @override
  bool get isMounted => _isMounted();

  @override
  bool get isDisposed => _isDisposed();

  @override
  MultiplexerBackendKind get backendKind => _backendKind();

  @override
  HerdrAdapter? get frameAdapter => _frameAdapter();

  @override
  HerdrSnapshotCache? get snapshotCache => _snapshotCache();

  @override
  HerdrCaretSnapshotReader? get injectedReader => _injectedReader();

  @override
  HerdrHyperlinkReader? get injectedHyperlinkReader =>
      _injectedHyperlinkReader();

  @override
  HerdrCaretSnapshotReader? get caretReader => _caretReader();

  @override
  set caretReader(HerdrCaretSnapshotReader? value) => _setCaretReader(value);

  @override
  HerdrStatus? get caretStatus => _caretStatus();

  @override
  set caretStatus(HerdrStatus? value) => _setCaretStatus(value);

  @override
  HerdrHyperlinkReader? get hyperlinkReader => _hyperlinkReader();

  @override
  set hyperlinkReader(HerdrHyperlinkReader? value) =>
      _setHyperlinkReader(value);

  @override
  void setFrameReader(HerdrPaneFrameReader reader) => _onFrameReader(reader);

  @override
  void clearViewCaret() => _onClearViewCaret();

  @override
  String? get currentPaneId => _currentPaneId();

  @override
  ScrollbackLinkCache? get scrollbackLinkCache => _scrollbackLinkCache();

  @override
  set scrollbackLinkCache(ScrollbackLinkCache? value) =>
      _setScrollbackLinkCache(value);

  @override
  HerdrScrollbackLinkReader? get scrollbackLinkReader =>
      _scrollbackLinkReader();

  @override
  set scrollbackLinkReader(HerdrScrollbackLinkReader? value) =>
      _setScrollbackLinkReader(value);

  @override
  HerdrScrollbackLinkHelperRunner? get injectedScrollbackLinkHelperRunner =>
      _injectedScrollbackLinkHelperRunner();

  @override
  List<String> Function() get bodyLinesFor => _bodyLinesFor;

  @override
  bool Function() get isActive => _isActive;

  @override
  bool Function() get isSelectModeActive => _isSelectModeActive;

  @override
  void Function() get notifyScrollbackLinksUpdated =>
      _notifyScrollbackLinksUpdated;

  @override
  ({Object? identity, int generation})? Function()
  get currentSnapshotIdentity => _currentSnapshotIdentity;
}
