// P4：root State 提供给组合适配器的 [TerminalScreenAccess] 实现。
//
// 从 root State（terminal_screen.dart）抽离这些访问器，让 root 文件
// 保持在 500 行以内。取值只来自 widget / framework / GlobalKey，
// 自身不保存状态（#125 断线体验的状态委托给 [TerminalReconnectPanel]）。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/backend/domain/pane_content_reader.dart';
import '../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import '../../widgets/scroll_to_bottom_button.dart'
    show ScrollToBottomButtonState;
import 'terminal_reconnect_panel.dart';
import 'terminal_screen_access.dart';
import 'widgets/ansi_text_view.dart' show AnsiTextViewState;

class TerminalScreenAccessImpl implements TerminalScreenAccess {
  TerminalScreenAccessImpl({
    required this.ref,
    required this.connectionId,
    required this.sessionNameOf,
    required this.sessionIdOf,
    required this.lastWindowIndexOf,
    required this.lastPaneIdOf,
    required this.deepLinkWindowNameOf,
    required this.deepLinkPaneIndexOf,
    required this.initialPaneIdOf,
    required this.injectedPaneContentReaderOf,
    required this.herdrCacheClockOf,
    required this.herdrCaretReaderOf,
    required this.herdrHyperlinkReaderOf,
    required this.herdrScrollbackLinkHelperRunnerOf,
    required BuildContext Function() contextOf,
    required bool Function() isMountedFn,
    required bool Function() isDisposedFn,
    required void Function() markNeedsBuildFn,
    required this.ansiTextViewKey,
    required this.scrollToBottomKey,
    required this.reconnectUi,
  }) : _contextOf = contextOf,
       _isMounted = isMountedFn,
       _isDisposed = isDisposedFn,
       _markNeedsBuild = markNeedsBuildFn;

  @override
  final WidgetRef ref;

  @override
  final String connectionId;
  final String? Function() sessionNameOf;
  final String? Function() sessionIdOf;
  final int? Function() lastWindowIndexOf;
  final String? Function() lastPaneIdOf;
  final String? Function() deepLinkWindowNameOf;
  final int? Function() deepLinkPaneIndexOf;
  final String? Function() initialPaneIdOf;
  final PaneContentReader? Function() injectedPaneContentReaderOf;
  final DateTime Function()? Function() herdrCacheClockOf;
  final HerdrCaretSnapshotReader? Function() herdrCaretReaderOf;
  final HerdrHyperlinkReader? Function() herdrHyperlinkReaderOf;
  final HerdrScrollbackLinkHelperRunner? Function()
  herdrScrollbackLinkHelperRunnerOf;
  final BuildContext Function() _contextOf;
  final bool Function() _isMounted;
  final bool Function() _isDisposed;
  final void Function() _markNeedsBuild;

  @override
  final GlobalKey<AnsiTextViewState> ansiTextViewKey;

  @override
  final GlobalKey<ScrollToBottomButtonState> scrollToBottomKey;

  /// #125 断线交互状态的所有者（由 root 创建与销毁）。
  final TerminalReconnectPanel reconnectUi;

  @override
  bool get isMounted => _isMounted();

  @override
  bool get isDisposed => _isDisposed();

  @override
  void markNeedsBuild() => _markNeedsBuild();

  @override
  BuildContext get context => _contextOf();

  @override
  String? get sessionName => sessionNameOf();

  @override
  String? get sessionId => sessionIdOf();

  @override
  int? get lastWindowIndex => lastWindowIndexOf();

  @override
  String? get lastPaneId => lastPaneIdOf();

  @override
  String? get deepLinkWindowName => deepLinkWindowNameOf();

  @override
  int? get deepLinkPaneIndex => deepLinkPaneIndexOf();

  @override
  String? get initialPaneId => initialPaneIdOf();

  @override
  PaneContentReader? get injectedPaneContentReader =>
      injectedPaneContentReaderOf();

  @override
  DateTime Function()? get herdrCacheClock => herdrCacheClockOf();

  @override
  HerdrCaretSnapshotReader? get herdrCaretReader => herdrCaretReaderOf();

  @override
  HerdrHyperlinkReader? get herdrHyperlinkReader => herdrHyperlinkReaderOf();

  @override
  HerdrScrollbackLinkHelperRunner? get herdrScrollbackLinkHelperRunner =>
      herdrScrollbackLinkHelperRunnerOf();

  // ---- #125 断线交互（委托给状态所有者）----

  @override
  void showCommErrorPanel({
    required String title,
    required String body,
    required String detail,
    required Future<void> Function() onRetry,
    VoidCallback? onEditServer,
  }) => reconnectUi.show(
    title: title,
    body: body,
    detail: detail,
    onRetry: onRetry,
    onEditServer: onEditServer,
  );

  @override
  void closeCommErrorPanel() => reconnectUi.close();

  @override
  void onConnectionRestored() => reconnectUi.onConnectionRestored();

  @override
  void syncReconnectCountdown({
    required bool isReconnecting,
    required bool isWaitingForNetwork,
    DateTime? nextRetryAt,
  }) => reconnectUi.sync(
    isReconnecting: isReconnecting,
    isWaitingForNetwork: isWaitingForNetwork,
    nextRetryAt: nextRetryAt,
  );
}
