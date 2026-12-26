// poll 本体与显示更新驱动（session-poll，迁移自 L2197-2413 / L2953-3110 的
// content 差分 / geometry / latency 部分）。
import 'dart:async';

import '../../../../providers/ssh_provider.dart';
import '../../../../providers/tmux_provider.dart';
import '../../../../providers/terminal_display_provider.dart';
import '../../../../services/backend/domain/multiplexer_backend.dart'
    show MultiplexerBackendKind;
import '../../../../services/backend/domain/pane_frame_reader.dart';
import '../../../../services/backend/domain/pane_read.dart';
import 'session_connection.dart';
import 'session_env.dart';
import 'session_models.dart';
import 'session_runtime.dart';

/// poll 循环本体（注入到 `SessionRuntimeController.pollTick`）。
class SessionPollEngine {
  SessionPollEngine(
    this.env,
    this.runtime, {
    required SessionConnectionFlow connection,
  }) : _connection = connection;

  final SessionEnv env;
  final SessionRuntimeController runtime;
  final SessionConnectionFlow _connection;

  /// `_pollPaneContent` 的迁移（C1/C7 走 port 调用）。
  Future<void> pollPaneContent() async {
    if (!runtime.canPoll || runtime.isPolling || env.host.isDisposed) return;
    runtime.isPolling = true;

    try {
      final sshNotifier = env.ref.read(sshProvider.notifier);
      final sshClient = sshNotifier.client;

      if (sshClient == null || !sshClient.isConnected) {
        final currentState = env.ref.read(sshProvider);
        if (!currentState.isReconnecting) {
          await _connection.attemptReconnect();
        }
        runtime.isPolling = false;
        return;
      }

      final paneId = runtime.targetSource?.currentPaneId;
      final reader = runtime.paneReader;
      final frameReader = runtime.frameReader;
      if (paneId == null || reader == null) {
        runtime.isPolling = false;
        return;
      }

      // A3改：开始 read 前记录目标同一性。
      final herdrIdentity = env.herdr.captureTargetIdentity();

      final startTime = DateTime.now();

      final snapshot = frameReader != null
          ? (await frameReader.read(
              PaneFrameRequest(PaneReadRequest.live(paneId: paneId)),
            )).toSnapshot()
          : await reader.readPane(PaneReadRequest.live(paneId: paneId));

      final endTime = DateTime.now();

      if (!env.host.isMounted || env.host.isDisposed) return;

      if (!env.herdr.isCurrentTargetIdentity(herdrIdentity)) return;

      // 由轮询触发的 pane indicator 重新设置（🤝#3）
      await env.herdr.refreshPaneIndicatorFromCache();

      // 更新光标位置与 pane 尺寸
      final geometry = snapshot.geometry;
      final w = geometry?.width ?? 0;
      final h = geometry?.height ?? 0;
      if (w > 0 && h > 0) {
        if (w != runtime.viewNotifier.value.paneWidth ||
            h != runtime.viewNotifier.value.paneHeight) {
          runtime.viewNotifier.value = runtime.viewNotifier.value.copyWith(
            paneWidth: w,
            paneHeight: h,
          );
          final currentActivePane = env.ref.read(tmuxProvider).activePane;
          if (currentActivePane != null) {
            env.ref
                .read(terminalDisplayProvider.notifier)
                .updatePane(currentActivePane.copyWith(width: w, height: h));
          }
        }

        final activePaneId = env.ref.read(tmuxProvider).activePaneId;
        if (activePaneId != null) {
          env.ref
              .read(tmuxProvider.notifier)
              .updateCursorPosition(
                activePaneId,
                snapshot.cursorX,
                snapshot.cursorY,
              );
        }
      }

      final processedOutput = snapshot.content;
      final paneModeOutput = snapshot.paneMode;

      // G7：latency（专用 notifier，唯一写入方）
      final latency = endTime.difference(startTime).inMilliseconds;
      if (env.host.isMounted && !env.host.isDisposed) {
        runtime.latencyNotifier.value = latency;
      }

      // 记录自适应轮询
      if (processedOutput == runtime.lastPolledContent) {
        runtime.unchangedPolls++;
      } else {
        runtime.unchangedPolls = 0;
        runtime.lastPolledContent = processedOutput;
      }

      // 内容有差异则更新（经 C1/C7 port；select 缓冲遵循 3 段契约）
      // hyperlinks（herdr OSC 8 超链接实验功能）也纳入差异判定，
      // 避免漏掉正文与 caret 相同、只有链接变化的 poll
      // （若变更判定不加链接的相等比较，正文相同、只有链接
      // 变化的更新就显示不出来）。
      final currentView = runtime.viewNotifier.value;
      if (processedOutput != currentView.content ||
          !caretEquals(snapshot.caret, currentView.caret) ||
          !paneHyperlinksEquals(snapshot.hyperlinks, currentView.hyperlinks)) {
        if (env.input.isSelectManualActive) {
          env.input.captureSelectUpdate(
            content: processedOutput,
            caret: snapshot.caret,
            hyperlinks: snapshot.hyperlinks,
            targetIdentity: herdrIdentity,
          );
        } else {
          runtime.scheduleUpdate(
            processedOutput,
            targetIdentity: herdrIdentity,
            caret: snapshot.caret,
            hyperlinks: snapshot.hyperlinks,
          );
        }
      }

      // 检测到 tmux copy-mode 时自动切换模式（view-input port）
      if (env.host.isMounted && !env.host.isDisposed) {
        final paneMode = paneModeOutput.trim();
        final isTmuxCopyMode = paneMode.isNotEmpty;
        env.input.observePaneMode(paneMode);
        if (isTmuxCopyMode && env.input.isScrollModeSourceNone) {
          env.input.handleTmuxCopyModeDetected();
        } else if (!isTmuxCopyMode && env.input.isCopyModeActive) {
          env.input.handleTmuxCopyModeEnded();
          runtime.applyBufferedUpdate();
        }
      }

      runtime.updatePollingInterval(
        copyModeActive:
            env.input.isCopyModeActive || env.input.isScrollSendActive,
      );
    } catch (e) {
      // A2：herdr 按异常类型分支。tmux 路径的断线检测已集中到 Path B（轮询
      // 开头的连接确认），因此这里不再尝试重连（#125）。
      if (runtime.backendKind == MultiplexerBackendKind.herdr) {
        await env.herdr.handlePollError(e);
      }
    } finally {
      runtime.isPolling = false;
    }
  }
}
