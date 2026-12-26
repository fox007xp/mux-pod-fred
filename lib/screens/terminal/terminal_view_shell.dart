import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/image_transfer_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/ssh_provider.dart';
import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/multiplexer_backend.dart';
import '../../services/custom_keys/custom_key_button.dart';
import '../../services/herdr/hyperlink/scrollback_link_cache.dart';
import '../../services/terminal/tmux_key_display.dart';
import '../../services/tmux/pane_navigator.dart';
import '../../theme/design_colors.dart';
import '../../utils/external_links.dart';
import '../../widgets/key_overlay_widget.dart';
import '../../widgets/scroll_to_bottom_button.dart';
import '../../l10n/l10n_ext.dart';
import 'herdr/herdr_types.dart';
import 'selector_launch.dart';
import 'session/session_models.dart';
import 'terminal_breadcrumb.dart';
import 'terminal_overlays.dart';
import 'terminal_reconnect_overlays.dart';
import 'terminal_shell_areas.dart';
import 'terminal_snack_bar_inset.dart';
import 'widgets/disconnect_bar.dart';
import 'widgets/ansi_text_view.dart';
import 'widgets/link_confirmation_dialog.dart';

/// 终端界面的展示树组装 widget。
///
/// 根 State 只负责「状态、生命周期与回调接线」；展示树主体（面包屑、终端显示、
/// 窗格指示器、滚动按钮、键浮层、图片进度、特殊键栏、各类 overlay）由本 widget
/// 构建。数据（notifier）与回调全部由根节点通过 props 注入；provider 的 watch
/// 限定在树内的 Consumer 内部（避免触发父级 build，维持 BUG-3 稳定性）。
/// watch 逻辑收拢在树内的 Consumer 内部（不触发父级 build，保证 BUG-3 的稳定性）。
/// （稳定性说明见上句）。
class TerminalViewShell extends ConsumerWidget {
  // ---- 展示数据（根节点持有的 notifier / 状态）----
  final ValueListenable<TerminalViewData> viewNotifier;
  final ValueListenable<HerdrDisplayData?> herdrDisplayNotifier;
  final ValueListenable<HerdrPaneIndicatorData?> herdrPaneIndicatorNotifier;
  final ValueListenable<int> latencyNotifier;
  final SshState sshState;
  final bool isConnecting;
  final String? connectionError;
  final int queuedCount;
  final MultiplexerBackendKind backendKind;
  final String? sessionName;

  /// herdr 滚动模式的链接缓存。
  /// 原样传给 [AnsiTextView.scrollbackLinkCache]。
  final ScrollbackLinkCache? scrollbackLinkCache;

  /// 当前滚动模式的快照 identity。
  /// 原样传给 [AnsiTextView.currentScrollbackSnapshotIdentity]。
  final ({Object? identity, int generation})? currentScrollbackSnapshotIdentity;

  // ---- 能力开关（取自根节点的 `_can*`）----
  final bool canSendText;
  final bool canSendSpecialKey;
  final bool canFocusDirection;
  final bool directInputEnabled;

  // ---- 模式与缩放 ----
  final TerminalMode mode;
  final double zoomScale;
  final bool isZoomed;
  final double effectiveZoom;
  final VoidCallback onExitToNormalMode;

  // ---- 控制器集合（由根节点创建并持有）----
  final ScrollController terminalScrollController;
  final GlobalKey<AnsiTextViewState> ansiTextViewKey;
  final GlobalKey<ScrollToBottomButtonState> scrollToBottomKey;
  final KeyOverlayState keyOverlayState;
  final KeyOverlayPosition keyOverlayPosition;

  // ---- 终端展示的回调 ----
  final void Function(KeyInputEvent)? onKeyInput;
  final void Function(KeyInputEvent)? onScrollSendKeyInput;
  final void Function(String key) onKeyPressed;
  final void Function(String tmuxKey) onSpecialKeyPressed;
  final ValueChanged<double> onZoomChanged;
  final VoidCallback onTerminalTap;
  final void Function(String direction)? onArrowSwipe;
  final void Function(int ticks)? onScrollSendTicks;
  final void Function(SwipeDirection)? onTwoFingerSwipe;
  final Map<SwipeDirection, bool>? navigableDirections;
  final bool isBottomLock;
  final VoidCallback onBottomTap;
  final VoidCallback onBottomLongPress;

  /// 滚动通知的跟随控制（view-input 的跟随控制器）。
  /// 为 null 时使用本容器内置的最小处理器（scrollSend 时消费事件）。
  final bool Function(ScrollNotification)? onScrollNotification;

  // ---- 面包屑选择器与菜单 ----
  final SelectorLaunchActions tmuxActions;
  final VoidCallback? onHerdrWorkspaceTap;
  final VoidCallback? onHerdrTabTap;
  final VoidCallback? onHerdrPaneTap;
  final VoidCallback? onHerdrPaneIndicatorTap;
  final VoidCallback onMenuOpen;
  final VoidCallback? onFileBrowser;

  // ---- 连接错误与重连 ----
  final VoidCallback onRetryNow;
  final VoidCallback onClearQueue;

  // ---- #125 断线 UX（注入根节点持有的状态）----
  final LayerLink headerLink;
  final GlobalKey reconnectIndicatorKey;
  final ValueListenable<int?> reconnectCountdown;
  final bool reconnectPanelVisible;
  final double reconnectArrowRight;
  final VoidCallback onToggleReconnectPanel;
  final String? commErrorPanelTitle;
  final String? commErrorPanelBody;
  final String? commErrorPanelDetail;
  final bool commErrorPanelExpanded;
  final VoidCallback onToggleCommErrorExpanded;
  final VoidCallback onRetryCommError;
  final VoidCallback onCloseCommError;

  /// 通信错误面板的"编辑服务器"动作（仅认证失败时非 null）。
  final VoidCallback? onEditServerCommError;

  // ---- 特殊键栏 ----
  final VoidCallback? onInputDialog;
  final VoidCallback onToggleDirectInput;
  final VoidCallback? onImagePickRequested;
  final void Function(CustomKeyButton)? onCustomButtonEdit;
  final VoidCallback? onManageCustomKeys;

  /// 向直接输入框请求焦点的信号（原样传给特殊键栏）。
  final ValueListenable<int>? directInputFocusRequests;

  const TerminalViewShell({
    super.key,
    required this.viewNotifier,
    required this.herdrDisplayNotifier,
    required this.herdrPaneIndicatorNotifier,
    required this.latencyNotifier,
    required this.sshState,
    required this.isConnecting,
    this.connectionError,
    required this.queuedCount,
    required this.backendKind,
    this.sessionName,
    this.scrollbackLinkCache,
    this.currentScrollbackSnapshotIdentity,
    required this.canSendText,
    required this.canSendSpecialKey,
    required this.canFocusDirection,
    required this.directInputEnabled,
    required this.mode,
    required this.zoomScale,
    required this.isZoomed,
    required this.effectiveZoom,
    required this.onExitToNormalMode,
    required this.terminalScrollController,
    required this.ansiTextViewKey,
    required this.scrollToBottomKey,
    required this.keyOverlayState,
    required this.keyOverlayPosition,
    this.onKeyInput,
    this.onScrollSendKeyInput,
    required this.onKeyPressed,
    required this.onSpecialKeyPressed,
    required this.onZoomChanged,
    required this.onTerminalTap,
    this.onArrowSwipe,
    this.onScrollSendTicks,
    this.onTwoFingerSwipe,
    this.navigableDirections,
    required this.isBottomLock,
    required this.onBottomTap,
    required this.onBottomLongPress,
    this.onScrollNotification,
    required this.tmuxActions,
    this.onHerdrWorkspaceTap,
    this.onHerdrTabTap,
    this.onHerdrPaneTap,
    this.onHerdrPaneIndicatorTap,
    required this.onMenuOpen,
    this.onFileBrowser,
    required this.onRetryNow,
    required this.headerLink,
    required this.reconnectIndicatorKey,
    required this.reconnectCountdown,
    required this.reconnectPanelVisible,
    required this.reconnectArrowRight,
    required this.onToggleReconnectPanel,
    this.commErrorPanelTitle,
    this.commErrorPanelBody,
    this.commErrorPanelDetail,
    required this.commErrorPanelExpanded,
    required this.onToggleCommErrorExpanded,
    required this.onRetryCommError,
    required this.onCloseCommError,
    this.onEditServerCommError,
    required this.onClearQueue,
    this.onInputDialog,
    required this.onToggleDirectInput,
    this.onImagePickRequested,
    this.onCustomButtonEdit,
    this.onManageCustomKeys,
    this.directInputFocusRequests,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 使用本地状态（不在此处使用 ref.watch）。
    // 注意：tmuxProvider 在各 Consumer 内部通过 ref.watch 获取，
    // 避免父级 build() 被轮询触发重建，从而保证 BottomSheet 稳定。
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return TerminalSnackBarInsetScope(
      bottomBar: !canSendSpecialKey
          ? DisconnectedBanner(isDark: isDark, backendKind: backendKind)
          : TerminalSpecialKeysArea(
              onKeyPressed: onKeyPressed,
              onSpecialKeyPressed: onSpecialKeyPressed,
              onInputDialog: onInputDialog,
              directInputEnabled: directInputEnabled,
              onToggleDirectInput: onToggleDirectInput,
              onImagePickRequested: onImagePickRequested,
              onCustomButtonEdit: onCustomButtonEdit,
              onManageCustomKeys: onManageCustomKeys,
              directInputFocusRequests: directInputFocusRequests,
            ),
      builder: (bottomBar) => Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            Column(
              children: [
                CompositedTransformTarget(
                  link: headerLink,
                  child: _buildBreadcrumbRow(context, ref),
                ),
                // 用头部正下方的红条提示断连/重连/错误状态
                // （不可点击，仅作状态展示）。
                if (sshState.isReconnecting ||
                    sshState.isDisconnected ||
                    sshState.hasError)
                  const DisconnectBar(),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    decoration: BoxDecoration(
                      border: Border.all(
                        // H2：即使在 scrollSend 模式下也显示模式边框（normal 以外的所有模式）
                        color: mode != TerminalMode.normal
                            ? DesignColors.warning
                            : Colors.transparent,
                        width: 3,
                      ),
                    ),
                    child: Stack(
                      children: [
                        _buildTerminalArea(context, ref),
                        TerminalPaneIndicatorArea(
                          backendKind: backendKind,
                          herdrPaneIndicatorNotifier:
                              herdrPaneIndicatorNotifier,
                          onHerdrPaneIndicatorTap: onHerdrPaneIndicatorTap,
                          tmuxActions: tmuxActions,
                        ),
                        // 滚动按钮：位于终端区域右下角
                        Positioned(
                          bottom: 8,
                          right: 16,
                          child: ScrollToBottomButton(
                            key: scrollToBottomKey,
                            locked: isBottomLock,
                            onPressed: onBottomTap,
                            onLongPress: onBottomLongPress,
                          ),
                        ),
                        // 按键浮层
                        KeyOverlayWidget(
                          overlayState: keyOverlayState,
                          position: keyOverlayPosition,
                        ),
                        // 通信错误面板（从底部滑入并淡入显示）。
                        TerminalCommErrorOverlay(
                          title: commErrorPanelTitle,
                          body: commErrorPanelBody,
                          detail: commErrorPanelDetail,
                          expanded: commErrorPanelExpanded,
                          onToggleExpanded: onToggleCommErrorExpanded,
                          onRetry: onRetryCommError,
                          onEditServer: onEditServerCommError,
                          onClose: onCloseCommError,
                        ),
                      ],
                    ),
                  ),
                ),
                // 图片上传进度条
                Consumer(
                  builder: (context, ref, _) {
                    final transfer = ref.watch(imageTransferProvider);
                    final isActive =
                        transfer.phase == ImageTransferPhase.uploading ||
                        transfer.phase == ImageTransferPhase.converting;
                    if (!isActive) return const SizedBox.shrink();
                    return LinearProgressIndicator(
                      value: transfer.uploadProgress > 0
                          ? transfer.uploadProgress
                          : null,
                      minHeight: 3,
                      backgroundColor: Colors.transparent,
                    );
                  },
                ),
                // 特殊键输入栏（当 `_canSendSpecialKey` 为 false 时
                // 显示未连接横幅并隐藏 mutation 操作入口）
                bottomBar,
              ],
            ),
            // 加载中遮罩层
            if (isConnecting)
              Container(
                color: isDark ? Colors.black54 : Colors.white70,
                child: const Center(child: CircularProgressIndicator()),
              ),
            // 重连详情面板（点击头部的 ReconnectingIndicator 展开/收起）。
            TerminalReconnectDetailOverlay(
              headerLink: headerLink,
              visible: reconnectPanelVisible,
              isReconnecting: sshState.isReconnecting,
              countdown: reconnectCountdown,
              attempt: sshState.reconnectAttempt,
              arrowRight: reconnectArrowRight,
              onRetryNow: onRetryNow,
            ),
          ],
        ),
      ),
    );
  }

  /// 面包屑行（按后端类型分支）。
  Widget _buildBreadcrumbRow(BuildContext context, WidgetRef ref) {
    // inventory: TERM-DIALOG-003
    if (backendKind == MultiplexerBackendKind.herdr) {
      return ValueListenableBuilder<HerdrDisplayData?>(
        valueListenable: herdrDisplayNotifier,
        builder: (context, display, _) {
          return TerminalBreadcrumbHeader(
            data: _buildHerdrBreadcrumb(context, display),
            mode: mode,
            onExitToNormalMode: onExitToNormalMode,
            isZoomed: isZoomed,
            effectiveZoom: effectiveZoom,
            latencyNotifier: latencyNotifier,
            sshState: sshState,
            queuedCount: queuedCount,
            onRetryNow: onRetryNow,
            reconnectCountdown: reconnectCountdown,
            reconnectIndicatorKey: reconnectIndicatorKey,
            onToggleReconnectPanel: onToggleReconnectPanel,
            canSendSpecialKey: canSendSpecialKey,
            onFileBrowser: onFileBrowser,
            onMenuOpen: onMenuOpen,
          );
        },
      );
    }
    return Consumer(
      builder: (context, ref, _) {
        final tmuxState = ref.watch(tmuxProvider);
        return TerminalBreadcrumbHeader(
          data: buildTmuxBreadcrumb(
            tmuxState: tmuxState,
            isDisconnected: !canSendSpecialKey,
            fallbackSessionName: sessionName ?? '',
            l10n: context.l10n,
            onSessionTap: () =>
                showSessionSelectorTap(context, tmuxActions, tmuxState),
            onWindowTap: () => showWindowSelectorTap(
              context,
              tmuxActions,
              tmuxState,
              showResizeWindowChooser: () =>
                  showResizeWindowChooserTap(context, tmuxActions, tmuxState),
            ),
            onPaneTap: () => showPaneSelectorTap(
              context,
              tmuxActions,
              tmuxState,
              showResizePaneChooser: () =>
                  showResizePaneChooserTap(context, tmuxActions, tmuxState),
            ),
          ),
          mode: mode,
          onExitToNormalMode: onExitToNormalMode,
          isZoomed: isZoomed,
          effectiveZoom: effectiveZoom,
          latencyNotifier: latencyNotifier,
          sshState: sshState,
          queuedCount: queuedCount,
          onRetryNow: onRetryNow,
          reconnectCountdown: reconnectCountdown,
          reconnectIndicatorKey: reconnectIndicatorKey,
          onToggleReconnectPanel: onToggleReconnectPanel,
          canSendSpecialKey: canSendSpecialKey,
          onFileBrowser: onFileBrowser,
          onMenuOpen: onMenuOpen,
        );
      },
    );
  }

  BreadcrumbData _buildHerdrBreadcrumb(
    BuildContext context,
    HerdrDisplayData? display,
  ) {
    return buildHerdrBreadcrumb(
      workspaceLabel: display?.workspaceLabel,
      tabId: display?.tabId,
      tabLabel: display?.tabLabel,
      paneId: display?.paneId,
      fallbackSessionName: sessionName ?? '',
      l10n: context.l10n,
      onSessionTap: onHerdrWorkspaceTap ?? () {},
      onWindowTap: onHerdrTabTap ?? () {},
      onPaneTap: onHerdrPaneTap ?? () {},
    );
  }

  /// 终端显示区域：ValueListenableBuilder + Consumer。
  ///
  /// 轮询更新通过 ValueNotifier 只重建这一子树。
  Widget _buildTerminalArea(BuildContext context, WidgetRef ref) {
    return RepaintBoundary(
      child: ValueListenableBuilder<TerminalViewData>(
        valueListenable: viewNotifier,
        builder: (context, viewData, _) {
          return Consumer(
            builder: (context, ref, _) {
              final cursor = ref.watch(
                tmuxProvider.select(
                  (s) => (
                    x: s.activePane?.cursorX ?? 0,
                    y: s.activePane?.cursorY ?? 0,
                  ),
                ),
              );
              return NotificationListener<ScrollNotification>(
                // inventory: TERM-SCROLL-002
                onNotification:
                    onScrollNotification ?? _onTerminalScrollNotification,
                child: AnsiTextView(
                  key: ansiTextViewKey,
                  text: viewData.content,
                  paneWidth: viewData.paneWidth,
                  paneHeight: viewData.paneHeight,
                  backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                  foregroundColor: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.9),
                  // 根据操作能力（`_can`）决定是否启用按键与滑动手势
                  // inventory: TERM-INPUT-001
                  // scrollSend 期间路由到专用按键处理器（H3、C8）
                  onKeyInput: mode == TerminalMode.scrollSend
                      ? onScrollSendKeyInput
                      : (canSendText ? onKeyInput : null),
                  onTap: onTerminalTap,
                  mode: mode,
                  zoomEnabled: true,
                  onZoomChanged: onZoomChanged,
                  verticalScrollController: terminalScrollController,
                  cursorX: cursor.x,
                  cursorY: cursor.y,
                  // Phase 4：herdr 光标位置（非 null 时按可见性、位置和范围绘制；
                  // 为 null 时保持原有绘制行为）。
                  caret: viewData.caret,
                  // herdr 普通显示的超链接信息（非 null 时经行对齐后叠加；
                  // 为 null 时保持原有行为，仅使用解析器识别出的链接）。
                  herdrHyperlinks: viewData.hyperlinks,
                  // herdr 滚动模式的链接缓存（identity 与 generation 比对及缓存
                  // 逻辑由 AnsiTextViewState 负责）。
                  scrollbackLinkCache: scrollbackLinkCache,
                  currentScrollbackSnapshotIdentity:
                      currentScrollbackSnapshotIdentity,
                  // inventory: TERM-INPUT-005
                  onArrowSwipe: canSendSpecialKey ? onArrowSwipe : null,
                  // inventory: TERM-SCROLL-006
                  onScrollSendTicks: onScrollSendTicks,
                  // inventory: TERM-NAV-007
                  onTwoFingerSwipe: canFocusDirection ? onTwoFingerSwipe : null,
                  navigableDirections: canFocusDirection
                      ? navigableDirections
                      : null,
                  // 点击 OSC 8 链接 → 启动协调器（唯一入口）
                  onLinkTap: (url) => openExternalLink(context, ref, url),
                ),
              );
            },
          );
        },
      ),
    );
  }

  bool _onTerminalScrollNotification(ScrollNotification notification) {
    // 模式为 scrollSend 时不向父级传播滚动通知
    // （避免 scrollSend 拖拽被当成横向滚动泄漏给父级，与原实现一致）。
    if (mode == TerminalMode.scrollSend) return true;
    return false;
  }

  /// 链接点击启动的唯一入口（🤝#3，Issue #61）。
  ///
  /// scheme 校验（[tryParseExternalHttpUri]，忽略非 https/http）→
  /// 按设置分支（`openLinksDirectly` 默认 OFF，经 [confirmExternalLink]
  /// 确认弹窗；ON 则直接启动）→ [launchExternalUri]。
  /// 启动失败静默忽略（不抛异常、无返回值）。
  @visibleForTesting
  static Future<void> openExternalLink(
    BuildContext context,
    WidgetRef ref,
    String url,
  ) async {
    final uri = tryParseExternalHttpUri(url);
    if (uri == null) return;
    final openDirectly = ref.read(settingsProvider).openLinksDirectly;
    if (!openDirectly) {
      final confirmed = await confirmExternalLink(context, uri);
      if (!confirmed) return;
    }
    await launchExternalUri(uri);
  }

  /// 窗格指示器（按后端区分：herdr 用 notifier，tmux 用 Consumer）。
}
