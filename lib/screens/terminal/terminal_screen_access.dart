// P4: root State（`_TerminalScreenState`）向组合适配器提供的最小访问
// 中立接口。
//
// 为了保持 root → adapter → ports → 本文件 的单向依赖，
// 从 `terminal_root_bindings.dart` 拆出（消除循环 import）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/backend/domain/pane_content_reader.dart';
import '../../services/herdr/caret/herdr_caret_snapshot_reader.dart';
import '../../services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import '../../services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import '../../widgets/scroll_to_bottom_button.dart'
    show ScrollToBottomButtonState;
import 'widgets/ansi_text_view.dart' show AnsiTextViewState;

/// root State（`_TerminalScreenState`）向 adapter 提供的最小访问。
///
/// 只有 framework / widget props / GlobalKey。端口实现与 env 创建在 adapter 侧。
abstract interface class TerminalScreenAccess {
  WidgetRef get ref;
  bool get isMounted;
  bool get isDisposed;
  BuildContext get context;
  void markNeedsBuild();

  // ---- #125 断开 UX: 通往 root 持有的显示状态的桥 ----

  /// 显示通信错误面板（检测到断开、重连失败）。
  ///
  /// [onEditServer] 仅在认证失败时传入（作为面板的"编辑服务器"动作）。
  void showCommErrorPanel({
    required String title,
    required String body,
    required String detail,
    required Future<void> Function() onRetry,
    VoidCallback? onEditServer,
  });

  /// 关闭通信错误面板（点击 ×、连接恢复时）。
  void closeCommErrorPanel();

  /// 真正恢复连接时重置（解除抑制标志 + 关闭面板）。
  void onConnectionRestored();

  /// 同步重连等待中的倒计时。
  void syncReconnectCountdown({
    required bool isReconnecting,
    required bool isWaitingForNetwork,
    DateTime? nextRetryAt,
  });

  // widget props
  String get connectionId;
  String? get sessionName;
  String? get sessionId;
  int? get lastWindowIndex;
  String? get lastPaneId;
  String? get deepLinkWindowName;
  int? get deepLinkPaneIndex;
  String? get initialPaneId;
  PaneContentReader? get injectedPaneContentReader;
  DateTime Function()? get herdrCacheClock;
  HerdrCaretSnapshotReader? get herdrCaretReader;

  /// 测试注入用: 普通显示的超链接 reader（herdr OSC 8 超链接
  /// 实验功能）。与 [herdrCaretReader] 走同一条路径（生产环境为 null）。
  HerdrHyperlinkReader? get herdrHyperlinkReader;

  /// 测试注入用: 滚动模式链接读取的 SSH 边界（helper
  /// runner）（herdr OSC 8 超链接实验功能）。
  /// 与 [herdrCaretReader] 走同一条路径（生产环境为 null）。
  HerdrScrollbackLinkHelperRunner? get herdrScrollbackLinkHelperRunner;

  // GlobalKey（root 持有，shell 与 AnsiTextView 使用）
  GlobalKey<AnsiTextViewState> get ansiTextViewKey;
  GlobalKey<ScrollToBottomButtonState> get scrollToBottomKey;
}
