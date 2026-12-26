import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/terminal_display_provider.dart';
import '../../../services/backend/domain/multiplexer_pane.dart';
import '../../../services/backend/domain/multiplexer_session.dart';
import '../../../services/backend/domain/multiplexer_window.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../services/herdr/herdr_resize_math.dart';
import '../../../widgets/dialogs/pane_chooser_dialog.dart';
import '../../../widgets/dialogs/resize_dialog.dart';
import 'herdr_messages.dart';
import 'herdr_navigation.dart';
import 'herdr_sync.dart';
import 'herdr_types.dart';

/// herdr 的 resize（C4：pane 选择弹窗、绝对值→相对值换算、整个终端）。
class HerdrResizeFlow {
  HerdrResizeFlow(this._host, this._sync);

  final HerdrHost _host;
  final HerdrSyncFlow _sync;

  /// 选择待调整大小的 pane 的弹窗（条件 2/3/10/11，用户决定①~③）。
  void showResizePaneChooser(
    List<MultiplexerSession> sessions,
    MultiplexerWindow window,
  ) {
    if (window.panes.isEmpty) {
      _host.recordSwitchEvent('resize stale abort: empty pane list');
      return;
    }
    _host.recordSwitchEvent('resize chooser shown');

    showDialog(
      context: _host.context,
      builder: (dialogContext) {
        return PaneChooserDialog(
          panes: window.panes,
          initialPaneId: _host.paneId,
          labelBuilder: (pane) => herdrPaneLabel(pane, _host.context.l10n),
          onResize: (paneId) {
            Navigator.pop(dialogContext);
            final pane = _sync.findPane(sessions, paneId);
            if (pane == null) {
              _host.recordSwitchEvent(
                'resize stale abort: pane not found ($paneId)',
              );
              return;
            }
            handleResizePane(pane, panes: window.panes);
          },
        );
      },
    );
  }

  /// 用绝对值（Cols/Rows）调整 herdr pane 大小（绝对值→相对值换算）。
  Future<void> handleResizePane(
    MultiplexerPane pane, {
    List<MultiplexerPane> panes = const [],
  }) async {
    if (_host.isResizing) return;
    if (!_host.can(const PaneCapabilities(resize: true))) return;

    final displayState = _host.ref.read(terminalDisplayProvider);
    final settings = _host.ref.read(settingsProvider);

    final result = await showDialog<ResizeResult>(
      context: _host.context,
      builder: (context) => HerdrResizePaneDialog(
        targetPaneId: pane.id,
        panes: panes,
        currentCols: pane.width,
        currentRows: pane.height,
        screenWidth: displayState.screenWidth,
        screenHeight: displayState.screenHeight,
        fontSize: displayState.calculatedFontSize,
        fontFamily: settings.fontFamily,
      ),
    );
    if (result == null || !_host.isMounted) return;

    _host.setResizing(true);
    _host.cancelPollTimer();
    try {
      final writer = _host.paneWriter;
      if (writer == null) return;

      await _resizeOneAxis(
        writer,
        pane: pane,
        panes: panes,
        horizontal: true,
        targetCells: result.cols,
      );
      await _resizeOneAxis(
        writer,
        pane: pane,
        panes: panes,
        horizontal: false,
        targetCells: result.rows,
      );

      await _host.syncAfterMutation(eventLabel: 'resize sync');
      _host.recordSwitchEvent(
        'resize executed: pane=${pane.id} cols=${result.cols} '
        'rows=${result.rows}',
      );
    } on PaneOperationNoopException catch (e) {
      // ignore: use_build_context_synchronously
      herdrShowNoop(_host.context, e);
      _host.recordSwitchEvent('resize no-op (reason: ${e.reason ?? '<null>'})');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'resize');
    } finally {
      _host.setResizing(false);
      if (_host.isMounted && !_host.isDisposed) _host.startPolling();
    }
  }

  /// 调整整个终端大小（Select Session 的 Resize 入口，用户要求）。
  Future<void> handleResizeTerminal() async {
    if (_host.isResizing) return;

    final bridge = _host.resizeBridge;
    if (bridge == null) {
      if (_host.isMounted && !_host.isDisposed) {
        // ignore: use_build_context_synchronously
        ScaffoldMessenger.of(_host.context).showSnackBar(
          SnackBar(content: Text(_host.context.l10n.termSshNotAvailable)),
        );
      }
      return;
    }

    final displayState = _host.ref.read(terminalDisplayProvider);
    final settings = _host.ref.read(settingsProvider);

    final current = await bridge.currentPtySize();
    if (!_host.isMounted || _host.isDisposed) return;

    final result = await showDialog<ResizeResult>(
      // ignore: use_build_context_synchronously
      context: _host.context,
      builder: (context) => HerdrResizeTerminalDialog(
        currentCols: current.cols,
        currentRows: current.rows,
        screenWidth: displayState.screenWidth,
        screenHeight: displayState.screenHeight,
        fontSize: displayState.calculatedFontSize,
        fontFamily: settings.fontFamily,
      ),
    );
    if (result == null || !_host.isMounted) return;

    _host.setResizing(true);
    _host.cancelPollTimer();
    try {
      final ok = await bridge.resize(result.cols, result.rows);
      if (!ok) {
        if (_host.isMounted && !_host.isDisposed) {
          // ignore: use_build_context_synchronously
          ScaffoldMessenger.of(_host.context).showSnackBar(
            SnackBar(content: Text(_host.context.l10n.termResizeFailedHerdr)),
          );
        }
        return;
      }
      if (!_host.isMounted || _host.isDisposed) return;
      await _host.syncAfterMutation(eventLabel: 'resize terminal sync');
    } catch (e) {
      await _host.handleMutationError(e, operationLabel: 'resize terminal');
    } finally {
      _host.setResizing(false);
      if (_host.isMounted && !_host.isDisposed) _host.startPolling();
    }
  }

  /// 根据各 pane 的 rect 计算容器（窗口）的单元格数。
  int _containerCells(List<MultiplexerPane> panes, {required bool horizontal}) {
    if (panes.isEmpty) return 0;
    var min = horizontal ? panes.first.left : panes.first.top;
    var max = 0;
    for (final p in panes) {
      final pos = horizontal ? p.left : p.top;
      final end = pos + (horizontal ? p.width : p.height);
      if (pos < min) min = pos;
      if (end > max) max = end;
    }
    return max - min;
  }

  /// 把单个轴向（横 = Cols / 纵 = Rows）的绝对值变化换算成相对量后发送。
  Future<void> _resizeOneAxis(
    PaneWriter writer, {
    required MultiplexerPane pane,
    required List<MultiplexerPane> panes,
    required bool horizontal,
    required int targetCells,
  }) async {
    final container = _containerCells(panes, horizontal: horizontal);
    final current = horizontal ? pane.width : pane.height;
    final delta = PaneResizeMath.absoluteToDelta(
      currentCells: current,
      targetCells: targetCells,
      containerCells: container,
    );
    if (delta == null || delta == 0) return;

    if (delta > 0) {
      final direction = PaneResizeMath.resolveDirection(
        target: pane,
        panes: panes,
        horizontal: horizontal,
        grow: true,
      );
      if (direction == null) return;
      await writer.resizePane(pane.id, direction, delta);
    } else {
      final side = PaneResizeMath.resolveDirection(
        target: pane,
        panes: panes,
        horizontal: horizontal,
        grow: false,
      );
      if (side == null) return;
      final neighbor = _adjacentPane(panes, pane.id, side);
      if (neighbor == null) return;
      await writer.resizePane(
        neighbor.id,
        herdrOppositeDirection(side),
        delta.abs(),
      );
    }
  }

  /// 根据 rect 重叠关系定位并返回 [direction] 方向上相邻的 pane。
  MultiplexerPane? _adjacentPane(
    List<MultiplexerPane> panes,
    String paneId,
    String direction,
  ) {
    MultiplexerPane? target;
    for (final p in panes) {
      if (p.id == paneId) {
        target = p;
        break;
      }
    }
    if (target == null || target.width <= 0 || target.height <= 0) return null;

    final right = target.left + target.width;
    final bottom = target.top + target.height;
    for (final p in panes) {
      if (p.id == paneId) continue;
      if (p.width <= 0 || p.height <= 0) continue;
      final overlapsVertically =
          p.top < bottom && p.top + p.height > target.top;
      final overlapsHorizontally =
          p.left < right && p.left + p.width > target.left;
      switch (direction) {
        case 'right':
          if (p.left >= right && overlapsVertically) return p;
        case 'left':
          if (p.left + p.width <= target.left && overlapsVertically) return p;
        case 'down':
          if (p.top >= bottom && overlapsHorizontally) return p;
        case 'up':
          if (p.top + p.height <= target.top && overlapsHorizontally) return p;
      }
    }
    return null;
  }
}
