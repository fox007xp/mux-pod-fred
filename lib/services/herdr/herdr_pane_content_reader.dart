// inventory: HERDR-READ-000
/// herdr 的 pane 内容读取实现。
///
/// 通过 [HerdrAdapter.paneRead] 执行
/// `herdr pane read <pane_id> --source <source> [--lines N] --raw`。herdr 没有
/// 光标位置和模式，所以快照里一律返回 0 / 空字符串（交给显示侧兜底）。
/// pane 尺寸也拿不到，因此
/// [MultiplexerPaneSnapshot.geometry] 为 null（回退到默认 80x24）。
///
/// live / scrollback 都通过持久 shell（`viaPersistent`）获取。
/// `pane read --lines N` 是指定行数的单条命令，
/// 不存在 tmux 那样的 live/deep 命令路径差异，因此不做按行数阈值
/// （`-120`/`-32768`）的隐式通道分离（bug2 / bug4 的
/// 根治方案）。
library;

import '../backend/domain/pane_content_reader.dart';
import '../backend/domain/pane_read.dart';
import 'herdr_adapter.dart';

class HerdrPaneContentReader implements PaneContentReader {
  final HerdrAdapter _adapter;

  HerdrPaneContentReader(this._adapter);

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    // AnsiTextView 用带 ANSI 的输入渲染颜色，所以始终用 --raw 获取
    // （tmux 侧的 pollPane/capturePane 相当于 escapeSequences: true）。
    final content = await _adapter.paneRead(
      request.paneId,
      source: 'recent',
      lines: request.maxLines,
      ansi: true,
      viaPersistent: true,
    );
    return MultiplexerPaneSnapshot(
      content: content.rawText,
      hasAnsi: content.hasAnsi,
    );
  }
}
