// Repro: 缺陷 3 打开底部弹窗后只闪现一下就立刻关闭
//
// 复现条件（基于静态分析的推断）:
// - _showMultiplexerSheet 用 showModalBottomSheet(isDismissible: true,
//   enableDrag: true) 显示弹窗（terminal_screen.dart:3941-3948）
// - 父级 (TerminalScreen) 的 rebuild 只有 sshProvider 监听器的 setState
//   （L788-791）这一条路径。轮询（L2411-2413 注释）与
//   tmuxProvider（L794-803 注释）在设计上不会触发父级 rebuild
// - 弹窗显示期间若 sshProvider 的 state 变化，父级会被 rebuild，
//   弹窗就可能被关闭
//
// 本测试用 widget 测试确认“sshProvider 的 state 变化 → 父级 rebuild → 弹窗是否关闭”。
// 真机上 SSH 连接状态迁移（keep-alive 超时
// → 重连、网络断开等）会引发同样的变化。
@Tags(['repro'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';

import '../helpers/fake_ssh_notifier.dart';
import '../helpers/terminal_test_scaffold.dart';

// 与 T10 测试相同的 herdr 2-workspace snapshot fixture。
const _kHerdrTwoWorkspaceSnapshot =
    '{"id":"cli:api:snapshot","result":{"snapshot":{"agents":[],'
    '"focused_pane_id":"w1:p1","focused_tab_id":"w1:t1",'
    '"focused_workspace_id":"w1","layouts":[],'
    '"panes":[{"agent_status":"unknown","cwd":"/tmp","focused":true,'
    '"foreground_cwd":"/tmp","pane_id":"w1:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w1:t1",'
    '"terminal_id":"term_1","workspace_id":"w1"},'
    '{"agent_status":"unknown","cwd":"/var","focused":false,'
    '"foreground_cwd":"/var","pane_id":"w2:p1","revision":0,'
    '"scroll":{"max_offset_from_bottom":0,"offset_from_bottom":0,'
    '"viewport_rows":23},"tab_id":"w2:t1",'
    '"terminal_id":"term_2","workspace_id":"w2"}],"protocol":17,'
    '"tabs":[{"agent_status":"unknown","focused":true,"label":"1","number":1,'
    '"pane_count":1,"tab_id":"w1:t1","workspace_id":"w1"},'
    '{"agent_status":"unknown","focused":false,"label":"1","number":1,'
    '"pane_count":1,"tab_id":"w2:t1","workspace_id":"w2"}],'
    '"version":"0.7.5","workspaces":[{"active_tab_id":"w1:t1",'
    '"agent_status":"unknown","focused":true,"label":"lab-ws1","number":1,'
    '"pane_count":1,"tab_count":1,"workspace_id":"w1"},'
    '{"active_tab_id":"w2:t1","agent_status":"unknown","focused":false,'
    '"label":"lab-ws2","number":1,"pane_count":1,"tab_count":1,'
    '"workspace_id":"w2"}]},"type":"session_snapshot"}}';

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
  group('Repro BUG-3: 底部弹窗因 sshProvider 变化而关闭', () {
    testWidgets('选择器显示期间 sshProvider 的 state 变化时弹窗关闭', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': _kHerdrTwoWorkspaceSnapshot,
          'herdr pane read w1:p1': 'content from p1\n',
          'herdr pane read w2:p1': 'content from p2\n',
        },
        settle: false,
      );

      // 打开 workspace 选择器（Select Session）
      await tester.tap(find.text('lab-ws1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Select Session'),
        findsOneWidget,
        reason: '前提: 弹窗处于显示状态',
      );

      // 修改 sshProvider 的 state（重连 → 迁移到 disconnected），
      // 诱发父级 rebuild（L788-791 的 setState）。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      final notifier = container.read(sshProvider.notifier) as FakeSshNotifier;
      await notifier.reconnect();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 弹窗是否仍在显示（若有缺陷则已关闭）
      final sheetStillVisible = find
          .text('Select Session')
          .evaluate()
          .isNotEmpty;
      debugPrint(
        '[Repro BUG-3] sshProvider 变化后的弹窗显示状态: '
        '${sheetStillVisible ? "继续显示" : "已关闭"}',
      );
      // NOTE: 这里用于复现观察。测试环境的行为可能与真机不同，
      // 所以不写成“关闭即记录为缺陷”，而是输出观察结果。
      expect(
        sheetStillVisible,
        isTrue,
        reason:
            '缺陷复现: sshProvider 的 state 变化导致底部弹窗关闭。'
            '真机上 SSH 连接状态迁移（keep-alive 超时 / 重连 / '
            '网络断开）同样会关闭弹窗',
      );
    });

    testWidgets('选择器显示期间 sshProvider 不变化时弹窗稳定显示'
        '（对照: T10 正常流程）', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': _kHerdrTwoWorkspaceSnapshot,
          'herdr pane read w1:p1': 'content from p1\n',
          'herdr pane read w2:p1': 'content from p2\n',
        },
        settle: false,
      );

      await tester.tap(find.text('lab-ws1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select Session'), findsOneWidget);

      // 状态不变时推进轮询，弹窗仍然保持显示
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('Select Session'),
        findsOneWidget,
        reason: '只要 sshProvider 不变化，弹窗就稳定显示',
      );
    });
  });
}
