import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/backend/domain/multiplexer_backend.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../../services/herdr/herdr_pane_frame_reader.dart';
import '../../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import '../../../services/tmux/commands/layout.dart';
import '../target_source.dart';
import 'herdr_types.dart';

class HerdrEnv {
  HerdrEnv({
    required this.ref,
    required this.contextProvider,
    required this.isMounted,
    required this.isDisposed,
    required this.backendKind,
    required this.can,
    required this.paneWriter,
    required this.sessionId,
    required this.workspaceLabel,
    required this.initialPaneId,
    required this.lastPaneId,
    required this.clock,
    required this.injectedCaretReader,
    required this.injectedHyperlinkReader,
    required this.hasInjectedPaneContentReader,
    required this.clearTmuxProvider,
    required this.suspendPolling,
    required this.recreateReaders,
    required this.resetTerminalMode,
    required this.resetView,
    required this.boostPolling,
    required this.startPolling,
    required this.resumePolling,
    required this.attemptReconnect,
    required this.cancelPollTimer,
    required this.setFrameReader,
    required this.clearViewCaret,
    required this.onSplitPaneRequested,
    required this.sheetHost,
    required this.showLabelInputDialog,
    required this.isResizing,
    required this.setResizing,
    required this.setTargetSource,
    required this.bodyLinesFor,
    required this.isActive,
    required this.isSelectModeActive,
    required this.notifyScrollbackLinksUpdated,
    required this.injectedScrollbackLinkHelperRunner,
    required this.currentSnapshotIdentity,
  });

  final WidgetRef ref;

  final BuildContext Function() contextProvider;

  final bool Function() isMounted;

  final bool Function() isDisposed;

  final MultiplexerBackendKind Function() backendKind;

  final bool Function(PaneCapabilities required) can;

  final PaneWriter? Function() paneWriter;

  final String? Function() sessionId;

  final String? Function() workspaceLabel;

  final String? Function() initialPaneId;

  final String? Function() lastPaneId;

  final DateTime Function()? clock;

  /// 测试注入的 caret reader（`TerminalScreen.herdrCaretReader`）。
  final HerdrCaretSnapshotReader? Function() injectedCaretReader;

  /// 测试注入的 hyperlink reader（`TerminalScreen.herdrHyperlinkReader`，
  /// herdr OSC 8 超链接实验功能）。与 [injectedCaretReader] 走同一路径
  /// （生产环境为 null）。
  final HerdrHyperlinkReader? Function() injectedHyperlinkReader;

  /// 诊断用：是否注入了 paneContentReader（与 HEAD 诊断字符串一致）。
  final bool Function() hasInjectedPaneContentReader;

  final VoidCallback clearTmuxProvider;

  final VoidCallback suspendPolling;

  final VoidCallback recreateReaders;

  final VoidCallback resetTerminalMode;

  final VoidCallback resetView;

  final VoidCallback boostPolling;

  final VoidCallback startPolling;

  final VoidCallback resumePolling;

  final VoidCallback attemptReconnect;

  final VoidCallback cancelPollTimer;

  final void Function(HerdrPaneFrameReader) setFrameReader;

  final VoidCallback clearViewCaret;

  final void Function(String paneId, SplitDirection direction)
  onSplitPaneRequested;

  final HerdrSheetHost? sheetHost;

  final Future<String?> Function(HerdrLabelDialogArgs args)
  showLabelInputDialog;

  final bool Function() isResizing;

  final void Function(bool value) setResizing;

  /// 将当前显示的 pane 数据源传递给会话（[TargetSource]）。
  /// 轮询从会话侧的 targetSource 读取当前 pane ID。
  final void Function(TargetSource) setTargetSource;

  /// 滚动模式下当前正文的行文本（纯文本）。
  ///
  /// 直接委托给 `TerminalViewportPort.bodyLineTexts()`。
  /// 原样传给 `HerdrScrollbackLinkReader.bodyLinesFor`。
  final List<String> Function() bodyLinesFor;

  /// 是否不在后台（`!runtime.isInBackground`）。
  /// 原样传给 `HerdrScrollbackLinkReader.isActive`。
  final bool Function() isActive;

  /// 当前是否处于 select 模式（`input.modeController.mode ==`
  /// TerminalMode.select`）。[HerdrCaretComposer.onScrollbackLinkReaderAssigned]
  /// 用于判断在 reader 尚未赋值时到达的视口确认消息，能否在赋值后重新发送。
  /// （判断条件的一部分）。
  final bool Function() isSelectModeActive;

  /// 滚动模式链接获取结果更新时的重绘通知
  /// （直接委托给 `access.markNeedsBuild()`）。
  /// 原样传给 `HerdrScrollbackLinkReader.onUpdated`。
  final void Function() notifyScrollbackLinksUpdated;

  /// 测试注入的滚动链接 helper runner（`TerminalScreen.
  /// herdrScrollbackLinkHelperRunner`）。与 [injectedCaretReader] 走同一路径
  /// （生产环境为 null）。仅替换 SSH 边界，reader 本体仍运行生产实现。
  /// 的生产版本实现。
  final HerdrScrollbackLinkHelperRunner? Function()
  injectedScrollbackLinkHelperRunner;

  /// 当前滚动模式的快照 identity。
  /// 直接委托给 `TerminalScrollFollowController.currentSnapshotIdentity`。
  /// 原样传给 `HerdrScrollbackLinkReader.currentSnapshotIdentity`。
  final ({Object? identity, int generation})? Function()
  currentSnapshotIdentity;
}

/// 统一管理 herdr 状态（2 个 notifier、环形缓冲、缓存、bridge）以及
/// 切换、世代（epoch）比对与监控入口（组合根）。
///
/// dispose 按仲裁方案 §4 拆分为 3 个方法：
/// [disposeBridge]（P1，最先单独执行）/ [disposeCaches]（P7）/ [disposeNotifiers]（P8）。
