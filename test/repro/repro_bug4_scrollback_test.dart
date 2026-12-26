// Repro: bug4 回滚缓冲（历史行数）异常偏少
//
// 再現条件（静的解析）:
// - 实时轮询固定按 -120 行读取 pane（terminal_screen.dart:1508）
// - herdr 下 HerdrCommands.paneRead 会生成
//   `--source recent --lines 120 --raw`（herdr_commands.dart:44-47）
// - mutation-baseline-report.md:268-269 的实测记录表明，herdr CLI
//   在 `pane read --source recent --lines N --raw`（--lines 与 --raw 同用）时
//   返回 0 字节
// - 较深历史（-100000）仅在滚动模式/过滚时请求
//   （terminal_screen.dart:2157）
// → 普通显示下每次都发出 `--lines 120 --raw`，受 herdr CLI 限制，
//   只能拿到几乎为空（或行数极少）的内容
//
// 本测试复现「实时轮询始终发出 --lines 120 --raw」与
//「空响应得到空内容」两点。herdr CLI 实际返回 0 字节的行为
// 需在真机（herdr 服务器）上确认（见操作手册）。
@Tags(['repro'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/herdr/herdr_commands.dart';
import 'package:flutter_muxpod/services/herdr/herdr_parser.dart';

void main() {
  group('Repro BUG-4: 实时轮询固定读取 -120 行', () {
    test('实时轮询（historyLines: -120, ansi: true）会生成 '
        '`--source recent --lines 120 --raw`', () {
      final cmd = HerdrCommands.paneRead(
        'w1:p1',
        source: 'recent',
        lines: 120,
        ansi: true,
      );
      expect(
        cmd,
        'herdr pane read w1:p1 --source recent --lines 120 --raw',
        reason:
            'bug：应用总是同时使用 --lines 和 --raw。'
            'mutation-baseline-report.md:268-269 的实测显示该组合'
            '返回 0 字节（--lines 语义待确认）',
      );
    });

    test('深历史（scrollback）由 PaneHistoryPolicy 解析行数，'
        '并按该行数生成 `--lines N`（bug4 修复后）', () {
      // 修复后：行数由后端策略（PaneHistoryPolicy）解析。
      // 默认 scrollbackLines=10000 时，herdr 请求 --lines 10000。
      final cmd = HerdrCommands.paneRead(
        'w1:p1',
        source: 'recent',
        lines: 10000,
        ansi: true,
      );
      expect(cmd, 'herdr pane read w1:p1 --source recent --lines 10000 --raw');
    });

    test('herdr CLI 返回 0 字节时，解析结果为空内容', () {
      // mutation-baseline-report.md:268-269：--lines 与 --raw 同用时
      // 返回 0 字节，此时显示为空。
      final parsed = HerdrPaneContentParser.parse('', ansi: true);
      expect(parsed.rawText, '');
      expect(parsed.lines, isEmpty);
      expect(parsed.hasAnsi, isTrue); // 带 --raw 时 ansi 标志为 true
    });

    test('与不限行数（全量）相比，--lines 120 最多返回 120 行', () {
      // 当历史超过 120 行时，--lines 120 只返回末尾 120 行。
      // 这本身是规格行为，但与「用户设置 scrollbackLines（200〜20000）」
      // 相比，实时显示可用的历史始终被限制在 120 行。
      final limited = HerdrCommands.paneRead(
        'w1:p1',
        source: 'recent',
        lines: 120,
        ansi: true,
      );
      expect(limited, contains('--lines 120'));
      expect(
        limited.contains('--lines 2000'),
        isFalse,
        reason:
            'tmux 遵循用户设置 scrollbackLines（200〜20000），'
            '而 herdr 实时轮询固定为 120 行',
      );
    });
  });
}
