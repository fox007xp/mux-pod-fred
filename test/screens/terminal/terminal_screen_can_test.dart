import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/tmux_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_writer.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';
import 'package:flutter_muxpod/services/tmux/tmux_models.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar.dart';

import '../../helpers/terminal_test_scaffold.dart';

// H4 等价性测试（T4 基本版）:
// 验证 `_can(capability)` 会按操作粒度判定能力。
// - herdr（T13 翻转后）: mutation 的各项能力有效，copy-mode / absoluteResize
//   在设计上为 false。
// - tmux: 全 capability true → mutation 有效。
//
// 同时验证 UI 期望（显示 SpecialKeysBar、隐藏未连接横幅）。
// ※ 仅未连接时全部能力为 false。连接后按后端能力以操作粒度
//   启用。

// G4 实测的快照 fixture（workspace label 为 lab-ws1 / pane 为 w1:p1）。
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

/// 分别要求 14 项能力的 `PaneCapabilities` 列表（用于 T4 的全 capability 验证）。
const List<PaneCapabilities> kAllCapabilityRequirements = [
  PaneCapabilities(sendText: true),
  PaneCapabilities(sendKeys: true),
  PaneCapabilities(focus: true),
  PaneCapabilities(split: true),
  PaneCapabilities(close: true),
  PaneCapabilities(rename: true),
  PaneCapabilities(zoom: true),
  PaneCapabilities(resize: true),
  PaneCapabilities(paste: true),
  PaneCapabilities(copyMode: true),
  PaneCapabilities(imageTransfer: true),
  PaneCapabilities(workspaceCrud: true),
  PaneCapabilities(tabCrud: true),
  PaneCapabilities(absoluteResize: true),
];

dynamic _state(WidgetTester tester) =>
    tester.state(find.byType(TerminalScreen));

void main() {
  group('TerminalScreen _can framework (T4、H4 等价性 → Phase 2 翻转 T13)', () {
    testWidgets('herdr backend: mutation capabilities enabled (T13)', (
      tester,
    ) async {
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

      final state = _state(tester);
      // 已放开的能力为 true（Q-02、T13/T15 翻转）。
      for (final required in [
        PaneCapabilities(sendText: true),
        PaneCapabilities(sendKeys: true),
        PaneCapabilities(focus: true),
        PaneCapabilities(split: true),
        PaneCapabilities(close: true),
        PaneCapabilities(rename: true),
        PaneCapabilities(zoom: true),
        PaneCapabilities(resize: true),
        PaneCapabilities(paste: true),
        PaneCapabilities(imageTransfer: true),
        PaneCapabilities(workspaceCrud: true),
        PaneCapabilities(tabCrud: true),
      ]) {
        expect(
          state.canForTesting(required),
          isTrue,
          reason: 'capability ${required.toString()} must be true',
        );
      }
      // 设计上为 false 的能力（无 copy-mode、仅相对 resize、Q-04）。
      for (final required in [
        PaneCapabilities(copyMode: true),
        PaneCapabilities(absoluteResize: true),
      ]) {
        expect(
          state.canForTesting(required),
          isFalse,
          reason: 'capability ${required.toString()} must be false',
        );
      }
      final caps = state.paneCapabilitiesForTesting();
      expect(caps.sendText, isTrue);
      expect(caps.imageTransfer, isTrue);
      expect(caps.absoluteResize, isFalse);

      // UI: 显示 SpecialKeysBar、隐藏未连接横幅（mutation 已放开）。
      expect(find.byType(SpecialKeysBar), findsOneWidget);
      expect(find.text('Not connected — viewing only'), findsNothing);

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束
      // （它不会被 dispose 取消，所以会在测试末尾处于 pending）。
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('tmux backend: 全 capability true → mutation 有效', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(tester);

      final state = _state(tester);
      // tmux 全部 capability 为 true
      for (final required in kAllCapabilityRequirements) {
        expect(
          state.canForTesting(required),
          isTrue,
          reason: 'capability ${required.toString()} must be true',
        );
      }
      // 同时要求多项能力也能满足（要求 ⊆ 当前能力）
      expect(
        state.canForTesting(
          const PaneCapabilities(sendText: true, focus: true, split: true),
        ),
        isTrue,
      );

      // UI: 显示 SpecialKeysBar、隐藏未连接横幅
      expect(find.byType(SpecialKeysBar), findsOneWidget);
      expect(find.text('Not connected — viewing only'), findsNothing);

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });
  });

  group('T9: stale tmuxProvider 对策（clear()）', () {
    testWidgets('herdr 会话建立时 stale 的 tmuxProvider 会被 clear()', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: _herdrConnection(),
        sessionName: 'lab-ws1',
        // 在连接前注入 stale 的 tmux 状态（残留）。
        tmuxInitialState: TmuxState(
          sessions: [
            TmuxSession(
              name: 'stale-session',
              windows: [
                TmuxWindow(
                  index: 0,
                  name: 'stale-win',
                  panes: const [
                    TmuxPane(index: 0, id: 'stale-p1', active: true),
                  ],
                ),
              ],
            ),
          ],
          activeSessionName: 'stale-session',
          activeWindowIndex: 0,
          activePaneId: 'stale-p1',
        ),
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      final state = container.read(tmuxProvider);
      // R3: 残留（activePaneId / currentTarget 等）不会混入 herdr 操作。
      expect(
        state.activeSessionName,
        isNull,
        reason: 'stale 的 tmuxProvider 会在 herdr 会话建立时被 clear() 销毁',
      );
      expect(state.activePaneId, isNull);
      expect(state.sessions, isEmpty);

      // 消化 `_scrollToCaret` 的 100ms 延迟定时器后干净结束。
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('_disconnect 时 tmuxProvider 会被 clear()（两种 backend）', (
      tester,
    ) async {
      await TerminalTestScaffold.pumpTerminalScreen(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      // tmux 连接后已有活动状态（scaffold 的 list-panes fixture）。
      expect(container.read(tmuxProvider).activeSessionName, isNotNull);

      // 通过设置菜单 → Disconnect 断开（与 TERM-DIALOG-011 相同路径）。
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      // 点击确认对话框的确定按钮（Disconnect 对话框的 Close）。
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      final cleared = container.read(tmuxProvider);
      expect(cleared.activeSessionName, isNull);
      expect(cleared.activePaneId, isNull);
      expect(cleared.sessions, isEmpty);
    });
  });
}
