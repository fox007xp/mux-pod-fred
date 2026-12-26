import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/backend/domain/multiplexer_pane.dart';
import '../../services/backend/domain/multiplexer_session.dart';
import '../../services/backend/domain/multiplexer_window.dart';
import '../../l10n/l10n_ext.dart';

/// 选择器当前位置（H-1：用于计算高亮项）。
///
/// 按后端保存当前展示的 session / window / pane 位置信息。
/// tmux 传入 provider 的活跃状态（activeSessionName / activeWindowIndex /
/// activeWindowId / activePaneId），herdr 传入从展示窗格派生的
/// 数值。所有字段均可空（尚未确定的层级为 null）。
class SelectorContext {
  /// 当前会话名称。
  final String? sessionName;

  /// 当前会话 / 工作区 ID（tmux: "$0" / herdr: "w1"）。
  ///
  /// 高亮判定（H-1）的唯一权威依据。同名标签（如 herdr 的 "tmp" w3/w4）
  /// 的歧义通过这个 ID 消除。仅在 ID 未知（旧数据等）时才回退到
  /// 按名称匹配。
  final String? sessionId;

  /// 当前窗口索引。
  final int? windowIndex;

  /// 当前窗口 ID（tmux: "@0" / herdr: "w1:t1"）。
  final String? windowId;

  /// 当前窗格 ID（tmux: "%0" / herdr: "w1:p1"）。
  final String? paneId;

  const SelectorContext({
    this.sessionName,
    this.sessionId,
    this.windowIndex,
    this.windowId,
    this.paneId,
  });
}

/// H-1：会话高亮判断（与 [SelectorContext] 的当前位置比对）。
///
/// 唯一依据是当前会话 ID（[MultiplexerSession.id] ==
/// [SelectorContext.sessionId]）。只要当前会话 ID 已知，
/// 就只按 ID 判断，不做名称匹配。这样即使是同名标签的
/// workspace（如 herdr 的 "tmp" w3/w4），也只有与当前 workspace ID 一致的
/// 那一项会被高亮。
///
/// 仅当 [SelectorContext.sessionId] 未知（旧数据等）时，才回退到名称匹配
/// 以及 paneId 前缀（如 "w1:"）的旧行为。
bool isCurrentSession(MultiplexerSession session, SelectorContext? current) {
  if (current == null) return false;
  // 唯一依据：是否与当前会话 ID 一致
  final currentSessionId = current.sessionId;
  final sessionId = session.id;
  if (currentSessionId != null && currentSessionId.isNotEmpty) {
    if (sessionId != null && sessionId == currentSessionId) return true;
    // paneId 是否属于当前会话（基于窗格来源的 ID 判断）
    final paneId = current.paneId;
    if (paneId != null &&
        sessionId != null &&
        paneId.startsWith('$sessionId:')) {
      return true;
    }
    return false;
  }
  // 回退逻辑：sessionId 未知时按名称匹配（旧行为）
  if (session.name == current.sessionName) return true;
  final paneId = current.paneId;
  return sessionId != null &&
      paneId != null &&
      paneId.startsWith('$sessionId:');
}

/// H-1：窗口高亮判断（与 [SelectorContext] 的当前位置比对）。
///
/// 唯一依据是当前窗口 ID（[MultiplexerWindow.id] ==
/// [SelectorContext.windowId]）。[windowId] 已知时只按 ID 匹配判断，
/// 仅当 [windowId] 未知时回退到按索引匹配（旧行为）。
bool isCurrentWindow(MultiplexerWindow window, SelectorContext? current) {
  if (current == null) return false;
  final currentWindowId = current.windowId;
  if (currentWindowId != null && currentWindowId.isNotEmpty) {
    return window.id == currentWindowId;
  }
  if (window.index == current.windowIndex) return true;
  return false;
}

/// H-1：窗格高亮判断（与 [SelectorContext] 的当前位置比对）。
bool isCurrentPane(MultiplexerPane pane, SelectorContext? current) =>
    pane.id == current?.paneId;

/// 异步加载的选择器内容（列表 + 头部操作按钮 + 顶部组件）。
class SelectorContent {
  final List<Widget> children;
  final List<Widget> headerActions;

  /// 显示在列表上方的组件（没有则为 null）。
  final Widget? top;
  const SelectorContent({
    this.children = const [],
    this.headerActions = const [],
    this.top,
  });
}

/// 通用单层选择器弹窗（选中即关闭，延续原 tmux 交互）。
///
/// 只展示一层传入的 [children]（调用方已构建好的列表项）。
/// 列表项的 onTap 由调用方负责「pop → 回调」，弹窗自身
/// 不维护下钻状态。三种弹窗（选择会话 / 选择窗口 /
/// 选择窗格）仅通过 [title] / [icon] / [children] / [headerActions] 的差异
/// 复用同一个类表达（M-6：标题统一管理）。
///
/// [headerActions] 是头部右侧的操作按钮（tmux 仅在具备操作能力（连接中）时由
/// 调用方构建）。[top] 是显示在列表上方的组件（如 tmux 窗格
/// 弹窗里的 [PaneLayoutVisualizer]）。高亮（H-1）由调用方根据 [SelectorContext]
/// 计算后传给各个列表项。
class MultiplexerSelectorSheet extends StatefulWidget {
  /// 弹窗标题（'Select Session' / 'Select Window' / 'Select Pane'）。
  final String title;

  /// 弹窗头部图标。
  final IconData icon;

  /// 列表中显示的列表项（由调用方构建）。
  final List<Widget> children;

  /// 头部右侧的操作按钮（没有则为空）。
  final List<Widget> headerActions;

  /// 显示在列表上方的组件（没有则为 null）。
  final Widget? top;

  /// 对于 top 组件会从加载中变为确定内容的选择器（herdr 窗格选择器），
  /// 固定 maxHeight 为 0.7，避免加载过程中弹窗高度跳动。
  final bool topExpected;

  /// 异步加载列表数据（针对 bug3 根因修复：立即打开弹窗 + loading/data/error 状态）。
  ///
  /// 返回值是 (children, headerActions, top) 组合。这样数据加载完成后头部的
  /// 操作按钮（如调整大小）和顶部组件（分割预览）也能同时确定，
  /// 因此一并返回 headerActions / top（保留 tooltip，根治 bug3）。
  final Future<SelectorContent> Function()? asyncContent;

  /// 拉取失败时的重试回调（没有则为 null）。
  final VoidCallback? retry;

  const MultiplexerSelectorSheet({
    super.key,
    required this.title,
    required this.icon,
    this.headerActions = const [],
    this.top,
    this.topExpected = false,
    this.asyncContent,
    this.retry,
    required this.children,
  });

  @override
  State<MultiplexerSelectorSheet> createState() =>
      MultiplexerSelectorSheetState();
}

class MultiplexerSelectorSheetState extends State<MultiplexerSelectorSheet> {
  /// 加载结果（为 null 表示加载中，错误通过 [_loadError] 表示）。
  SelectorContent? _content;
  Object? _loadError;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.asyncContent != null) {
      _load();
    }
  }

  void _load() {
    setState(() {
      _loading = true;
      _loadError = null;
      _content = null;
    });
    widget.asyncContent!().then(
      (content) {
        if (!mounted) return;
        setState(() {
          _content = content;
          _loading = false;
        });
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _loadError = e;
          _loading = false;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasTop =
        widget.top != null || widget.topExpected || _content?.top != null;
    final maxHeight = MediaQuery.of(context).size.height * (hasTop ? 0.7 : 0.6);
    final topWidget = _content?.top ?? widget.top;

    final loader = widget.asyncContent;
    if (loader != null) {
      final headerActions = _content?.headerActions ?? widget.headerActions;
      final body = _loading
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          : _loadError != null
          ? _buildError(context, colorScheme)
          : ListView(
              shrinkWrap: true,
              children: _content?.children ?? const <Widget>[],
            );
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(context, colorScheme, headerActions),
            Divider(height: 1, color: colorScheme.outline),
            if (topWidget != null) ...[
              topWidget,
              Divider(height: 1, color: colorScheme.outline),
            ],
            Flexible(child: body),
            const SizedBox(height: 16),
          ],
        ),
      );
    }

    // 传统的同步 children 展示分支。
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildHeader(context, colorScheme, widget.headerActions),
          Divider(height: 1, color: colorScheme.outline),
          if (topWidget != null) ...[
            topWidget,
            Divider(height: 1, color: colorScheme.outline),
          ],
          Flexible(
            child: ListView(shrinkWrap: true, children: widget.children),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ColorScheme colorScheme,
    List<Widget> headerActions,
  ) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(widget.icon, color: colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            widget.title,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
            ),
          ),
          if (headerActions.isNotEmpty) ...[const Spacer(), ...headerActions],
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context, ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, color: colorScheme.error),
          const SizedBox(height: 8),
          Text(
            context.l10n.termFailedToLoad,
            style: TextStyle(color: colorScheme.onSurface),
          ),
          const SizedBox(height: 8),
          if (widget.retry != null)
            FilledButton(
              onPressed: () {
                widget.retry!();
                _load();
              },
              child: Text(context.l10n.termRetry),
            ),
        ],
      ),
    );
  }
}
