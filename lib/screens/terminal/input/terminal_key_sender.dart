import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../services/backend/domain/wheel_encoder.dart'
    show ScrollSendKind;
import '../../../services/herdr/herdr_commands.dart' show HerdrCommandException;
import '../../../services/herdr/herdr_errors.dart' show isHerdrInvalidKey;
import '../../../services/ssh/input_queue.dart' show InputQueue;
import '../../../services/terminal/tmux_key_display.dart'
    show KeyOverlayCategory, TmuxKeyDisplay;
import '../../../widgets/key_overlay_widget.dart' show KeyOverlayState;
import '../widgets/ansi_terminal_model.dart' show KeyInputEvent;
import 'terminal_input_ports.dart'
    show TerminalInputCapabilities, TerminalInputHost, TerminalPaneSendPort;

/// [TerminalKeySender.sendMultilineText] 的结果。
enum MultilineSendResult {
  /// 已发送或已入队。空文本没有内容可发送，不算失败，也归这一类。
  sent,

  /// 未连接时发送多行文本：已拒绝、没有入队（对应既有的
  /// `termMultilineNeedsConnection` 提示）。
  needsConnection,

  /// 没发出去：不支持粘贴、没有目标 pane，或粘贴抛异常（对应
  /// `termInputSendFailed` 提示）。
  failed,
}

/// 按键 / 特殊键 / paste / 输入队列 / copy-mode 命令的唯一所有者
/// （TERM-INPUT-001~011、C2）。
///
/// 持有 [InputQueue] 与 [KeyOverlayState]、浮层 1500ms 定时器，
/// 严格遵守 HEAD 的 `_sendKeyData` / `_sendKey` / `_sendSpecialKey` 的异常行为差异
/// （sendKeyData 完全静默，sendKey/sendSpecialKey 只通知 `invalid_key`），
/// 不得改变。
class TerminalKeySender {
  TerminalKeySender({
    required this.ref,
    required this.send,
    required this.caps,
    required this.host,
    required bool Function() copyModeDetected,
  }) : _copyModeDetected = copyModeDetected;

  final WidgetRef ref;
  final TerminalPaneSendPort send;
  final TerminalInputCapabilities caps;
  final TerminalInputHost host;
  final bool Function() _copyModeDetected;

  // 输入队列（保留断开连接期间的输入）。
  final InputQueue _inputQueue = InputQueue();

  /// 积压数量（HEAD `_inputQueue.length`，用于 root 的 `queuedCount` 显示）。
  int get queuedLength => _inputQueue.length;

  /// 丢弃发送队列（HEAD `_inputQueue.clear()`，root 的 ClearQueue 入口）。
  void clearQueue() => _inputQueue.clear();

  // 按键浮层。
  final KeyOverlayState _keyOverlayState = KeyOverlayState();
  Timer? _keyOverlayTimer;

  /// 浮层显示状态（root 传给 shell，相当于 HEAD 的 `_keyOverlayState`，
  /// 输入侧与显示侧共享同一个实例）。
  KeyOverlayState get keyOverlayState => _keyOverlayState;

  // --- 发送入口（SpecialKeysBar / AnsiTextView 接线） ---

  /// 发送特殊键 + 显示浮层（TERM-INPUT-004/007）。
  void sendSpecialKeyWithOverlay(String tmuxKey) {
    // ignore: unawaited_futures
    sendSpecialKey(tmuxKey);
    showKeyOverlay(tmuxKey);
  }

  /// 发送字面按键 + 显示快捷键浮层（TERM-INPUT-003）。
  void sendKeyWithOverlay(String key) {
    // ignore: unawaited_futures
    sendKey(key);
    if (TmuxKeyDisplay.isShortcutKey(key)) {
      showKeyOverlay(key);
    }
  }

  /// 浮层显示逻辑（与 HEAD 的 `_showKeyOverlay` 相同）。
  void showKeyOverlay(String key) {
    final settings = ref.read(settingsProvider);
    if (!settings.showKeyOverlay) return;

    final category = TmuxKeyDisplay.categoryOf(key);
    if (category == null) return;

    final enabled = switch (category) {
      KeyOverlayCategory.modifier => settings.keyOverlayModifier,
      KeyOverlayCategory.special => settings.keyOverlaySpecial,
      KeyOverlayCategory.arrow => settings.keyOverlayArrow,
      KeyOverlayCategory.shortcut => settings.keyOverlayShortcut,
    };
    if (!enabled) return;

    _keyOverlayState.show(TmuxKeyDisplay.displayText(key));
    _keyOverlayTimer?.cancel();
    _keyOverlayTimer = Timer(const Duration(milliseconds: 1500), () {
      _keyOverlayState.hide();
    });
  }

  // --- 来自 AnsiTextView 的按键输入 ---

  /// 普通模式的按键输入（与 HEAD 的 `_handleKeyInput` 相同）。
  void handleKeyInput(KeyInputEvent event) {
    // 无法发送文本时禁用按键输入。
    if (!caps.canSendText) return;
    // 特殊键按 tmux 格式发送（带浮层）。
    if (event.isSpecialKey && event.tmuxKeyName != null) {
      sendSpecialKeyWithOverlay(event.tmuxKeyName!);
    } else {
      // 普通字符按字面发送。
      // ignore: unawaited_futures
      sendKeyData(event.data);
    }
  }

  // inventory: TERM-INPUT-011
  /// scrollSend 专用按键处理（无浮层、无队列、D2）。
  void handleScrollSendKeyInput(KeyInputEvent event) {
    // D2：检测到 copy-mode 时立即丢弃发送（R1 对策）。
    if (_copyModeDetected()) return;
    // 未连接时立即丢弃（不入队、R6）。
    if (!send.isConnected) return;

    if (event.isSpecialKey && event.tmuxKeyName == 'PPage') {
      // ignore: unawaited_futures
      sendScrollKey(up: true);
    } else if (event.isSpecialKey && event.tmuxKeyName == 'NPage') {
      // ignore: unawaited_futures
      sendScrollKey(up: false);
    } else {
      // 字符键与其他特殊键走 sendText 能力门控（(b)，依赖 literal）。
      if (!caps.canSendText) return;
      // ignore: unawaited_futures
      sendScrollText(event.data);
    }
  }

  /// scrollSend 期间的 PgUp/PgDn 发送（`sendScroll(kind: key)`、C8）。
  Future<void> sendScrollKey({required bool up}) async {
    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) return;
    try {
      await writer.sendScroll(
        paneId,
        kind: ScrollSendKind.key,
        up: up,
        ticks: 1,
      );
      send.boostPolling();
    } on HerdrCommandException catch (e) {
      send.recordHerdrSwitchEvent(
        'scrollSend key send error (${e.runtimeType})',
      );
    } catch (e) {
      send.recordHerdrSwitchEvent(
        'scrollSend key send error (${e.runtimeType})',
      );
    }
  }

  /// scrollSend 期间的字符键发送（`writer.sendText`，无队列、C8）。
  Future<void> sendScrollText(String data) async {
    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) return;
    try {
      await writer.sendText(paneId, data);
      send.boostPolling();
    } on HerdrCommandException catch (e) {
      send.recordHerdrSwitchEvent(
        'scrollSend text send error (${e.runtimeType})',
      );
    } catch (e) {
      send.recordHerdrSwitchEvent(
        'scrollSend text send error (${e.runtimeType})',
      );
    }
  }

  // --- 发送主体 ---

  /// 通过 PaneWriter 发送按键数据（tmux: send-keys -l / herdr: send-text）。
  ///
  /// **异常完全静默**（与 `_sendKey` 不同，不通知 `invalid_key`）。
  Future<void> sendKeyData(String data) async {
    // 无法发送文本时不发送。
    if (!caps.canSendText) return;

    // 连接已断开时加入队列。
    if (!send.isConnected) {
      final wasOverflow = _inputQueue.isOverflow;
      _inputQueue.enqueue(data);
      if (!wasOverflow && _inputQueue.isOverflow && host.isMounted) {
        host.notifyInputQueueFull();
      }
      if (host.isMounted) host.markNeedsBuild(); // 更新入队状态
      return;
    }

    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) return;

    try {
      await writer.sendText(paneId, data);
      send.boostPolling();
    } catch (_) {
      // 按键发送错误静默忽略。
    }
  }

  /// 通过 PaneWriter 发送按键（字面键 / 特殊键都支持、Q-07）。
  Future<void> sendKey(String key, {bool literal = true}) async {
    // 无法发送文本时不发送。非字面键（特殊键）按 sendKeys 能力
    // 判定。
    if (literal ? !caps.canSendText : !caps.canSendSpecialKey) return;

    // 连接已断开时加入队列（仅字面键）。
    if (!send.isConnected) {
      if (literal) {
        final wasOverflow = _inputQueue.isOverflow;
        _inputQueue.enqueue(key);
        if (!wasOverflow && _inputQueue.isOverflow && host.isMounted) {
          host.notifyInputQueueFull();
        }
        if (host.isMounted) host.markNeedsBuild(); // 更新入队状态
      }
      return;
    }

    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) return;

    try {
      if (literal) {
        await writer.sendText(paneId, key);
      } else {
        await writer.sendKey(paneId, key);
      }
      send.boostPolling();
    } on HerdrCommandException catch (e) {
      // 防御性处理（Q-07 覆盖了全部按键发送路径，通常不会发生、R9）：
      // 只对 `invalid_key` 做分类通知，其余按原有方式静默忽略。
      if (isHerdrInvalidKey(e)) {
        host.notifyHerdrInvalidKey();
      }
    } catch (_) {
      // 按键发送错误静默忽略（状态由轮询更新）。
    }
  }

  /// 通过 PaneWriter 发送 tmux 特殊键（Ctrl+C、Escape 等、T8）。
  Future<void> sendSpecialKey(String tmuxKey) async {
    // 无法发送特殊键时不发送。
    if (!caps.canSendSpecialKey) return;

    // 特殊键在连接断开时不发送（不入队）。
    if (!send.isConnected) return;

    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) return;

    try {
      // 通过 PaneWriter（tmux: send-keys / herdr: PaneKeyMap 的发送路径）。
      await writer.sendKey(paneId, tmuxKey);
      send.boostPolling();
    } on HerdrCommandException catch (e) {
      if (isHerdrInvalidKey(e)) {
        host.notifyHerdrInvalidKey();
      }
    } catch (_) {
      // 按键发送错误静默忽略（状态由轮询更新）。
    }
  }

  /// 发送多行文本（tmux: load-buffer + paste-buffer / herdr: send-text）。
  ///
  /// 返回值见 [MultilineSendResult]。这里不显示失败提示：输入面板是 modal
  /// 路由，会盖住页面级 SnackBar，提示由调用方在面板关闭后显示。
  Future<MultilineSendResult> sendMultilineText(String text) async {
    if (text.isEmpty) return MultilineSendResult.sent;

    // 无法 paste 时不发送。
    if (!caps.canPaste) return MultilineSendResult.failed;

    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    if (writer == null || paneId == null) {
      return MultilineSendResult.failed;
    }

    final payload = text;

    if (!send.isConnected) {
      // Multi-line paste via send-keys would re-introduce the race condition
      // fixed by PR #51. Reject the operation and ask the user to retry once
      // connected rather than silently queuing via the legacy path.
      if (text.contains('\n') && host.isMounted) {
        return MultilineSendResult.needsConnection;
      } else {
        // 队列满了 enqueue 什么都不做。这时不能报 sent：调用方会据此关闭输入
        // 面板并清掉草稿，命令就静默丢了。
        final queuedBefore = _inputQueue.length;
        _inputQueue.enqueue(text);
        if (_inputQueue.length == queuedBefore) {
          return MultilineSendResult.failed;
        }
        if (host.isMounted) host.markNeedsBuild();
        return MultilineSendResult.sent;
      }
    }

    try {
      await writer.pasteText(paneId, payload);
      send.boostPolling();
      return MultilineSendResult.sent;
    } catch (e) {
      debugPrint('[Terminal] paste-buffer send failed: $e');
      return MultilineSendResult.failed;
    }
  }

  /// 发送已入队的输入（C2，由 session 的 `_onReconnectSuccess` 调用）。
  Future<void> flushInputQueue() async {
    if (_inputQueue.isEmpty) return;

    final queuedInput = _inputQueue.flush();
    if (queuedInput.isNotEmpty) {
      // inventory: TERM-INPUT-002
      await sendKeyData(queuedInput);
    }
  }

  // --- tmux copy-mode ---

  /// 进入 tmux copy-mode（TERM-COPY-001）。
  Future<void> enterTmuxCopyMode() async {
    if (!caps.canCopyMode) return;
    if (!send.isConnected) return;
    final target = send.currentTmuxTarget;
    if (target == null) return;
    try {
      await send.enterCopyMode(target);
    } catch (_) {}
  }

  /// 退出 tmux copy-mode（TERM-COPY-002）。
  Future<void> cancelTmuxCopyMode() async {
    if (!caps.canCopyMode) return;
    if (!send.isConnected) return;
    final target = send.currentTmuxTarget;
    if (target == null) return;
    try {
      await send.exitCopyMode(target);
    } catch (_) {}
  }

  /// 测试钩子：发送特殊键（由 root 转发）。
  void sendSpecialKeyForTesting(String tmuxKey) {
    // ignore: unawaited_futures
    sendSpecialKey(tmuxKey);
  }

  /// P5：销毁浮层 1500ms 定时器与 [KeyOverlayState]。
  void dispose() {
    _keyOverlayTimer?.cancel();
    _keyOverlayTimer = null;
    _keyOverlayState.dispose();
  }
}
