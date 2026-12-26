import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_content_reader.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_read.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';
import 'package:flutter_muxpod/services/herdr/herdr_commands.dart';

import '../../helpers/terminal_test_scaffold.dart';

// G4 实测快照 fixture（workspace label 为 lab-ws1，pane 为 w1:p1）。
// 重新解析仍得到同一 pane（w1:p1），因此可构造不触发切换提交、仅 epoch
// 递增的场景（A3改、epoch 比对的 epoch 维度）。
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

List<String> _switchEvents(WidgetTester tester) {
  final dynamic state = tester.state(find.byType(TerminalScreen));
  return List<String>.from(state.herdrSwitchEventsForTesting());
}

/// 将 w1:p1 的 read 挂起在 [gate] 上的 reader（模拟 in-flight 窗口）。
///
/// 用于验证：挂起期间显示目标变化时，await 完成时的 epoch 比对会丢弃该结果
///（A3改、paneId 维度）。
class _GatedHerdrPaneContentReader implements PaneContentReader {
  _GatedHerdrPaneContentReader(this.gate);

  /// 对 w1:p1 的 read 会在此 gate 上挂起。
  final Completer<MultiplexerPaneSnapshot> gate;

  /// 请求 read 的 pane ID 记录（用于断言）。
  final List<String> requestedPaneIds = [];

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    requestedPaneIds.add(request.paneId);
    if (request.paneId == 'w1:p1') return gate.future;
    return const MultiplexerPaneSnapshot(content: 'fresh p2 content\n');
  }
}

/// 可脚本化控制轮询/回滚响应的 reader。
///
/// - 实时 read（[PaneReadPurpose.live]）返回 [pollContent]。
/// - 回滚 read（[PaneReadPurpose.scrollback]）返回 [deepContent]。
/// - [gate] 非 null 时，仅将下一次实时 read 挂起一次
///  （形成让缓冲区写入确定的 in-flight 窗口）。
/// - [failNextPoll] 为 true 时，下一次实时 read
///  以 target-not-found 失败（触发重新解析 = 强制重取 → epoch++）。
class _ScriptedHerdrPaneContentReader implements PaneContentReader {
  String pollContent = 'live-1\n';
  String deepContent = 'deep-1\n';
  bool failNextPoll = false;
  Completer<void>? gate;

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    // 回滚使用与实时不同的响应（按 read intent 区分、bug4 根本修复）。
    if (request.purpose == PaneReadPurpose.scrollback) {
      return MultiplexerPaneSnapshot(content: deepContent);
    }
    final g = gate;
    if (g != null) {
      gate = null; // one-shot
      await g.future;
    }
    if (failNextPoll) {
      failNextPoll = false;
      throw const HerdrTargetNotFoundException(
        kind: HerdrTargetNotFoundKind.pane,
        message: 'no such pane',
        errorCode: 'pane_not_found',
        exitCode: 1,
      );
    }
    return MultiplexerPaneSnapshot(content: pollContent);
  }
}

/// 将回滚 read 挂起在 [gate] 上的 reader（用于验证 _loadHistoryForScroll 丢弃结果）。
class _GatedDeepHistoryReader implements PaneContentReader {
  _GatedDeepHistoryReader(this.gate);

  final Completer<MultiplexerPaneSnapshot> gate;
  bool failNextPoll = false;
  final String pollContent = 'live-1\n';

  @override
  Future<MultiplexerPaneSnapshot> readPane(PaneReadRequest request) async {
    // 回滚 read（按 read intent 识别）。
    if (request.purpose == PaneReadPurpose.scrollback) return gate.future;
    if (failNextPoll) {
      failNextPoll = false;
      throw const HerdrTargetNotFoundException(
        kind: HerdrTargetNotFoundKind.pane,
        message: 'no such pane',
        errorCode: 'pane_not_found',
        exitCode: 1,
      );
    }
    return const MultiplexerPaneSnapshot(content: 'live-1\n');
  }
}

/// 通过设置菜单（设置图标 → 模式切换）进入选择（select）模式。
///
/// 实时轮询运行时 pumpAndSettle 不会结束，因此手动 pump 推进
/// 底部弹窗动画。
Future<void> _enterSelectMode(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.settings));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.text('Select / Copy Text'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('TerminalScreen herdr epoch matching (A3改)', () {
    testWidgets(
      'poll discards an in-flight read whose target changed during the await '
      '(cache epoch + currentPaneId)',
      (tester) async {
        final gate = Completer<MultiplexerPaneSnapshot>();
        final reader = _GatedHerdrPaneContentReader(gate);

        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: _herdrConnection(),
          sessionName: 'lab-ws1',
          initialPaneId: 'w1:p1',
          paneContentReader: reader,
          execOutputs: {'herdr api snapshot': kHerdrSnapshotFixture},
          settle: false,
        );

        // 首次轮询正挂起在 w1:p1 的 read 上（in-flight）。
        expect(reader.requestedPaneIds, contains('w1:p1'));

        // 挂起期间将显示目标切换到 w1:p2（切换提交的唯一入口）。
        final dynamic state = tester.state(find.byType(TerminalScreen));
        state.switchHerdrTargetForTesting('w1:p2');
        await tester.pump();

        // 释放之前挂起的 read → 比对发现 paneId 不一致 → 结果被丢弃。
        gate.complete(
          const MultiplexerPaneSnapshot(content: 'stale p1 content\n'),
        );
        await tester.pump();

        // 下一次轮询读取新目标 w1:p2。
        await tester.pump(const Duration(milliseconds: 150));

        expect(
          find.textContaining('fresh p2 content'),
          findsWidgets,
          reason: '显示切换后的目标内容',
        );
        expect(
          find.textContaining('stale p1 content'),
          findsNothing,
          reason: 'await 期间目标发生变化的 in-flight read 应被丢弃',
        );
      },
    );

    testWidgets(
      'buffered update is discarded when the epoch changed during scroll mode '
      '(re-resolve to the same pane)',
      (tester) async {
        final reader = _ScriptedHerdrPaneContentReader();

        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: _herdrConnection(),
          sessionName: 'lab-ws1',
          initialPaneId: 'w1:p1',
          paneContentReader: reader,
          execOutputs: {'herdr api snapshot': kHerdrSnapshotFixture},
          settle: false,
        );

        // 首次轮询内容已显示。
        expect(find.textContaining('live-1'), findsWidgets);

        // 进入滚动模式（应用深历史 deep-1）。
        await _enterSelectMode(tester);
        expect(find.textContaining('deep-1'), findsWidgets);

        // 先挂起下一次轮询 read，再替换缓冲区内容。
        // 2500ms 超过自适应轮询上限（2000ms），因此必定
        // 至少触发一次轮询并使 read 进入 in-flight。
        reader.pollContent = 'buffered-content\n';
        final gate = Completer<void>();
        reader.gate = gate;
        await tester.pump(const Duration(milliseconds: 2500));
        gate.complete();
        await tester.pump();

        // in-flight read 完成 → 因处于滚动模式而写入缓冲区
        //（显示目标一致性以 epoch 0 记录）。
        expect(find.textContaining('buffered-content'), findsNothing);

        // 下一次轮询以 target-not-found 失败 → 强制重取 → epoch++
        //（因重新解析到同一 pane，不发生切换，缓冲区保留）。
        // 间隔已因内容变化重置为 50ms，因此推进 90ms 足够。
        reader.failNextPoll = true;
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          _switchEvents(tester).any((e) => e.contains('re-resolve succeeded')),
          isTrue,
          reason: '发生了重新解析（epoch++）',
        );

        // 替换重新解析后的轮询内容（防止被丢弃的内容再次应用）。
        reader.pollContent = 'post-resolve\n';

        // 退出滚动模式 → 应用缓冲区时 epoch 不一致 → 丢弃。
        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();
        expect(
          find.textContaining('buffered-content'),
          findsNothing,
          reason: 'epoch 已变化的缓冲内容不应被应用',
        );

        await tester.pump(const Duration(milliseconds: 150));
        expect(
          find.textContaining('post-resolve'),
          findsWidgets,
          reason: '丢弃后应显示下一次轮询的新内容',
        );
      },
    );

    testWidgets(
      'deep history read is discarded when the epoch changed during the await',
      (tester) async {
        final gate = Completer<MultiplexerPaneSnapshot>();
        final reader = _GatedDeepHistoryReader(gate);

        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: _herdrConnection(),
          sessionName: 'lab-ws1',
          initialPaneId: 'w1:p1',
          paneContentReader: reader,
          execOutputs: {'herdr api snapshot': kHerdrSnapshotFixture},
          settle: false,
        );

        // 进入滚动模式 → 深历史 read 在 gate 上挂起。
        await _enterSelectMode(tester);

        // 挂起期间让轮询失败以触发重新解析（epoch++、同 pane、无切换）。
        // 2500ms 超过轮询间隔上限（2000ms），必定触发。
        reader.failNextPoll = true;
        await tester.pump(const Duration(milliseconds: 2500));
        expect(
          _switchEvents(tester).any((e) => e.contains('re-resolve succeeded')),
          isTrue,
          reason: '发生了重新解析（epoch++）',
        );

        // 释放深历史 → 比对发现 epoch 不一致 → 丢弃。
        gate.complete(
          const MultiplexerPaneSnapshot(content: 'stale deep content\n'),
        );
        await tester.pump();

        expect(
          find.textContaining('stale deep content'),
          findsNothing,
          reason: 'await 期间 epoch 变化的深历史不应被应用',
        );
        expect(
          find.textContaining('live-1'),
          findsWidgets,
          reason: '丢弃后应保持实时显示内容',
        );
      },
    );
  });
}
