// P4：终端界面外壳底部与右上角区域的部件。
//
// 从外壳（terminal_view_shell.dart）按职责拆分出的独立组件。
// 包含窗格指示器（右上）与特殊键输入栏（底部），provider 的
// watch 都收敛在各自的 ConsumerWidget 内（避免触发父组件重 build）。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/custom_keys_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/tmux_provider.dart';
import '../../services/backend/domain/multiplexer_backend.dart';
import '../../services/custom_keys/custom_key_button.dart';
import '../../widgets/special_keys_bar.dart';
import 'herdr/herdr_types.dart';
import 'pane_layout_painter.dart';
import 'selector_launch.dart';

/// 窗格指示器（右上角，按后端分支展示）。
class TerminalPaneIndicatorArea extends ConsumerWidget {
  final MultiplexerBackendKind backendKind;
  final ValueListenable<HerdrPaneIndicatorData?> herdrPaneIndicatorNotifier;
  final VoidCallback? onHerdrPaneIndicatorTap;
  final SelectorLaunchActions tmuxActions;

  const TerminalPaneIndicatorArea({
    super.key,
    required this.backendKind,
    required this.herdrPaneIndicatorNotifier,
    required this.onHerdrPaneIndicatorTap,
    required this.tmuxActions,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Positioned(
      top: 8,
      right: 8,
      child: backendKind == MultiplexerBackendKind.herdr
          ? ValueListenableBuilder<HerdrPaneIndicatorData?>(
              valueListenable: herdrPaneIndicatorNotifier,
              builder: (context, data, _) {
                if (data == null) return const SizedBox.shrink();
                return PaneIndicatorShell(
                  panes: data.panes,
                  activePaneId: data.activePaneId,
                  onTap: onHerdrPaneIndicatorTap ?? () {},
                );
              },
            )
          : buildTmuxPaneIndicator(
              tmuxActions,
              ref.watch(tmuxProvider),
              onTap: () => showPaneSelectorTap(
                context,
                tmuxActions,
                ref.watch(tmuxProvider),
                showResizePaneChooser: () => showResizePaneChooserTap(
                  context,
                  tmuxActions,
                  ref.watch(tmuxProvider),
                ),
              ),
            ),
    );
  }
}

/// 特殊键输入栏（在 Consumer 内 watch，避免父组件重 build）。
class TerminalSpecialKeysArea extends ConsumerWidget {
  final void Function(String key) onKeyPressed;
  final void Function(String tmuxKey) onSpecialKeyPressed;
  final VoidCallback? onInputDialog;
  final bool directInputEnabled;
  final VoidCallback onToggleDirectInput;
  final VoidCallback? onImagePickRequested;
  final void Function(CustomKeyButton)? onCustomButtonEdit;
  final VoidCallback? onManageCustomKeys;

  /// 请求直接输入框获得焦点的信号（原样传给 [SpecialKeysBar]）。
  final ValueListenable<int>? directInputFocusRequests;

  const TerminalSpecialKeysArea({
    super.key,
    required this.onKeyPressed,
    required this.onSpecialKeyPressed,
    this.onInputDialog,
    required this.directInputEnabled,
    required this.onToggleDirectInput,
    this.onImagePickRequested,
    this.onCustomButtonEdit,
    this.onManageCustomKeys,
    this.directInputFocusRequests,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customKeys = ref.watch(customKeysProvider);
    // 只通过 select 监听 cjkMode / keepKeyboardOnEnter：不触发外层 build，
    // 只重建 SpecialKeysBar 子树
    final cjkMode = ref.watch(settingsProvider.select((s) => s.cjkMode));
    final keepKeyboardOnEnter = ref.watch(
      settingsProvider.select((s) => s.keepKeyboardOnEnter),
    );
    return SpecialKeysBar(
      // inventory: TERM-INPUT-006
      onKeyPressed: onKeyPressed,
      onSpecialKeyPressed: onSpecialKeyPressed,
      // inventory: TERM-INPUT-009
      onInputTap: onInputDialog,
      directInputEnabled: directInputEnabled,
      cjkMode: cjkMode,
      keepKeyboardOnEnter: keepKeyboardOnEnter,
      onDirectInputToggle: onToggleDirectInput,
      // inventory: TERM-FILE-002
      onImagePickRequested: onImagePickRequested,
      customButtons: customKeys.buttons,
      rows: customKeys.rows,
      onCustomButtonEdit: onCustomButtonEdit,
      onManageButtons: onManageCustomKeys,
      directInputFocusRequests: directInputFocusRequests,
    );
  }
}
