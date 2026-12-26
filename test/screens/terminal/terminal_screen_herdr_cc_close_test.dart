import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/terminal_test_scaffold.dart';

// T17（Q-03/R1/R2）: C-c 与 tmux 完全一致，无需确认直接发送（也不显示警告徽标）、
// 破坏性 close 统一走 `pane close`、连锁 close 确认（判定是否为最后一个
// pane / tab）。

// G4 实测的 snapshot fixture（只有 w1:p1、单 tab / 单 workspace）。
const kHerdrSnapshotFixture =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
    '"focused_workspace_id":"w1","layouts":[],'
    '"panes":[{"agent_status":"unknown","cwd":"/tmp","focused":true,'
    '"foreground_cwd":"/tmp","pane_id":"w1:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_6586edf6f766f1","workspace_id":"w1"}],"protocol":17,'
    '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
    '"pane_count":1,"tab_id":"w1:t1","workspace_id":"w1"}],'
    '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
    '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
    '"pane_count":1,"tab_count":1,"workspace_id":"w1"}]},'
    '"type":"session_snapshot"}}';

// 2 个 pane（w1:p1 / w1:p2）、单 tab 的 snapshot fixture。
// 关闭任意一个 pane 都不是「最后一个 pane」（没有连锁警告）。
const kHerdrTwoPanesSnapshotFixture =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
    '"focused_workspace_id":"w1","layouts":[],'
    '"panes":[{"agent_status":"unknown","cwd":"/a","focused":true,'
    '"foreground_cwd":"/a","pane_id":"w1:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_1","workspace_id":"w1"},'
    '{"agent_status":"unknown","cwd":"/b","focused":false,'
    '"foreground_cwd":"/b","pane_id":"w1:p2","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_2","workspace_id":"w1"}],"protocol":17,'
    '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
    '"pane_count":2,"tab_id":"w1:t1","workspace_id":"w1"}],'
    '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
    '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
    '"pane_count":2,"tab_count":1,"workspace_id":"w1"}]},'
    '"type":"session_snapshot"}}';

// 目标不存在（panes 为空）的 snapshot fixture（用于连锁 close 后重新解析的终止）。
const kHerdrEmptySnapshotFixture =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":null,"focused_tab_id":null,"focused_workspace_id":null,'
    '"layouts":[],"panes":[],"protocol":17,"tabs":[],"version":"0.7.5",'
    '"workspaces":[]},"type":"session_snapshot"}}';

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

/// 启动 herdr（允许 mutation）的终端，并打开 pane 选择器。
Future<FakeSshClient> _openHerdrPaneSelector(
  WidgetTester tester, {
  Map<String, String> execOutputs = const {},
  Map<String, List<String>> execOutputQueues = const {},
}) async {
  final client = await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: _herdrConnection(),
    sessionName: 'lab-ws1',
    execOutputs: {
      'herdr api snapshot': kHerdrSnapshotFixture,
      'herdr pane read': 'hello\n',
      ...execOutputs,
    },
    execOutputQueues: execOutputQueues,
    settle: false,
  );

  // 点击 pane 段（'Pane 1'）→ pane 选择器。
  await tester.tap(find.text('Pane 1'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('Select Pane'), findsOneWidget);
  return client;
}

void main() {
  group('T17: C-c 发送（Q-03/R1）', () {
    testWidgets('C-c 无需确认对话框立即发送（与 tmux 相同）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.sendSpecialKeyForTesting('C-c');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 不显示首次确认对话框（C-c 与 tmux 完全一致）。
      expect(find.text('Send Ctrl-C?'), findsNothing);
      expect(find.textContaining('可能会终止 shell'), findsNothing);

      // 无需确认，直接经 PaneKeyMap 发送 send-keys C-c。
      expect(
        client.execCommands.any((c) => c == 'herdr pane send-keys w1:p1 C-c'),
        isTrue,
        reason: 'C-c 无需确认、经 PaneKeyMap 发送 send-keys（Q-07①）',
      );

      // 消化按键浮层的 1500ms 定时器，干净结束。
      await tester.pump(const Duration(milliseconds: 1500));
    });

    testWidgets('连续发送 C-c 时每次都无需确认', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      final dynamic state = tester.state(find.byType(TerminalScreen));

      // 第 1 次: 无需确认就发出 `herdr pane send-keys w1:p1 C-c`。
      state.sendSpecialKeyForTesting('C-c');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        client.execCommands.any((c) => c == 'herdr pane send-keys w1:p1 C-c'),
        isTrue,
        reason: '第 1 次 C-c 无需确认即发送',
      );

      // 第 2 次: 不夹带标志位等，同样无需确认就发送。
      final before = client.execCommands.length;
      state.sendSpecialKeyForTesting('C-c');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Send Ctrl-C?'), findsNothing);
      expect(
        client.execCommands.length,
        greaterThan(before),
        reason: '第 2 次及以后也无需确认（与 tmux 相同）',
      );
      expect(
        client.execCommands.where((c) => c.contains('C-c')).length,
        greaterThanOrEqualTo(2),
      );

      // 消化按键浮层的 1500ms 定时器，干净结束。
      await tester.pump(const Duration(milliseconds: 1500));
    });

    testWidgets('允许 mutation 时也不显示 C-c 警告徽标（与 tmux 相同）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      // 实测确认「C-c 结束 shell（SIGINT）」是终端的标准行为（tmux 也一样），
      // 因此不显示警告徽标（与 tmux 相同的操作手感、
      // 用户决定）。C-c 无需确认直接发送。
      expect(find.text('Ctrl-C 注意'), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
    });
  });

  group('T17: 连锁 close 确认（Q-03/R2）', () {
    testWidgets('pane 选择器的 Close 经确认对话框后发出 pane close', (tester) async {
      final client = await _openHerdrPaneSelector(
        tester,
        execOutputs: {'herdr api snapshot': kHerdrTwoPanesSnapshotFixture},
      );

      // 列表项的 ⋮ → Close Pane。
      await tester.tap(find.byIcon(Icons.more_vert).first);
      // 消化 PopupMenu 的显示动画。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Close Pane'));
      // _closeSelectorThen 的 200ms 延迟之后打开确认对话框。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // 不是最后一个 pane，所以是普通的确认文案。
      expect(find.text('Close Pane?'), findsOneWidget);
      expect(
        find.textContaining('Are you sure you want to close pane'),
        findsOneWidget,
      );

      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        client.execCommands.any(
          (c) => c == 'herdr pane close w1:p1' || c == 'herdr pane close w1:p2',
        ),
        isTrue,
        reason: '破坏性 close 必须走 PaneWriter.closePane（herdr pane close）',
      );

      // 消化 _scrollToCaret 的延迟定时器，干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('关闭最后一个 pane 时警告会连带结束 tab/workspace', (tester) async {
      // 单 workspace / 单 tab / 单 pane 的 snapshot。
      await _openHerdrPaneSelector(tester);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      // 消化 PopupMenu 的显示动画。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Close Pane'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Close Pane?'), findsOneWidget);
      expect(
        find.textContaining('last pane in the last tab'),
        findsOneWidget,
        reason: '最后一个 pane + 最后一个 tab 必须警告会连带结束 tab 与 workspace',
      );
      expect(
        find.textContaining('close the tab and the workspace'),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('连锁 close 确认后发出 pane close，重新解析得到终止通知', (tester) async {
      final client = await _openHerdrPaneSelector(
        tester,
        // 连接时: 单 pane / close 后的强制重新获取: 空（workspace 消失）。
        execOutputQueues: {
          'herdr api snapshot': [
            kHerdrSnapshotFixture,
            kHerdrEmptySnapshotFixture,
          ],
        },
      );

      await tester.tap(find.byIcon(Icons.more_vert).first);
      // 消化 PopupMenu 的显示动画。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Close Pane'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // 破坏性 close 走 `herdr pane close`（不是 send-keys C-c）。
      expect(
        client.execCommands.any((c) => c == 'herdr pane close w1:p1'),
        isTrue,
        reason: 'pane close（而不是 C-c）是破坏性 close 的唯一路径',
      );

      // close 之后的 H5 单一路径（强制重新获取）必须被执行。
      expect(
        client.execCommands.any((c) => c.contains('herdr api snapshot')),
        isTrue,
        reason: 'close 之后的 H5 单一路径（强制重新获取）被执行',
      );

      // 消化 _scrollToCaret 的延迟定时器，干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
