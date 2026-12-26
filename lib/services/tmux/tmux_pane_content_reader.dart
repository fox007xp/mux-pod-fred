import '../backend/domain/pane_content_reader.dart';
import '../backend/domain/pane_read.dart';
import 'tmux_command_executor.dart';
import 'tmux_facade.dart';

/// tmux 窗格内容读取实现。
///
/// 实时轮询（最近行 + 光标 + 模式）走
/// [TmuxFacade.pollPane]（persistent 通道）以及滚动回溯
/// （较深的回溯）使用 [TmuxFacade.capturePane]（exec 独立通道）拉取。
/// 滚动回溯通过独立通道获取，避免阻塞轮询热路径
/// （如按键输入）的事件不被阻断。
class TmuxPaneContentReader implements PaneContentReader {
  final TmuxCommandExecutor _executor;

  TmuxPaneContentReader(this._executor);

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    // 滚动回溯：不走 poll（persistent）而走 exec 通道的 capturePane
    // 一次性批量拉取全部滚动回溯（将大量输出与热路径隔离）。
    if (request.purpose == PaneReadPurpose.scrollback) {
      final content = await tmuxFacade.capturePane(
        _executor,
        target: request.paneId,
        escapeSequences: true,
        startLine: -request.maxLines,
      );
      return MultiplexerPaneSnapshot(
        content: content.rawText,
        geometry: PaneGeometry(width: content.width, height: content.height),
        hasAnsi: content.hasAnsiColors,
      );
    }

    final snapshot = await tmuxFacade.pollPane(
      _executor,
      target: request.paneId,
      historyLines: -request.maxLines,
    );
    return MultiplexerPaneSnapshot(
      content: snapshot.content.rawText,
      geometry: PaneGeometry(
        width: snapshot.paneWidth,
        height: snapshot.paneHeight,
      ),
      cursorX: snapshot.cursorX,
      cursorY: snapshot.cursorY,
      paneMode: snapshot.paneMode,
      hasAnsi: snapshot.content.hasAnsiColors,
    );
  }
}
