// P4 回归测试（行为对齐 · herdr 切换）：固定 `switchHerdrTarget` 时 view 的
// content 与 caret 立即清空这一行为（对应 NG-1/NG-2）。
//
// 原 HEAD 的 `_switchHerdrTarget`（L4108-4120）依次执行
// ① `viewNotifier.copyWith(content: '', caret: null)` ② `hasInitialScrolled = false`
// ①②③（第③步为 `resetTerminalMode()`）。重构后，`resetView`（①②）与
// `resetTerminalMode`（③）由 herdr 控制器的 `_switchTarget` 调用。
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';

import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_layout_fixtures.dart'
    show kHerdrTwoPaneLayoutSnapshotFixture;

Connection _herdrConnection() {
  return Connection(
    id: 'test-conn',
    name: 'Herdr Server',
    host: 'testhost',
    port: 22,
    username: 'user',
    multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
    createdAt: DateTime(2025, 1, 1),
  );
}

void main() {
  group('P4 对齐：切换 herdr 时 view 立即清空（NG-1）', () {
    testWidgets('调用 switchHerdrTargetForTesting 后旧窗格的 content 立即消失', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        initialPaneId: 'w1:p1',
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'content from pane\n',
        },
        settle: false,
      );

      // 初始界面显示的是 w1:p1 的内容
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      AnsiTextView ansi() =>
          tester.widget<AnsiTextView>(find.byType(AnsiTextView));
      expect(ansi().text, contains('content from pane'));

      // 切换后紧接着的下一帧 view 即被清空（不残留旧 content）
      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.switchHerdrTargetForTesting('w1:p2');
      await tester.pump();
      expect(ansi().text, isEmpty, reason: '切换后不应残留旧窗格 content（原实现为立即清空）');

      // 同时间接保证光标已清空（不显示 MuxPod 光标 span）：
      // 对新的目标窗格（w1:p2）的轮询已经开始
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        client.execCommands.any((c) => c.contains('herdr pane read w1:p2')),
        isTrue,
        reason: '切换后轮询目标变为新的 pane ID',
      );
    });
  });
}
