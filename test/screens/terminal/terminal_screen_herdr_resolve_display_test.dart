import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr (backend flow / display)', () {
    testWidgets('shows pane content without tmux setup', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\nworld\n',
        },
        settle: false,
      );

      // tmux 的初始化（版本确认、树获取、会话创建）在
      // herdr 下完全不执行。
      expect(client.execCommands.any((c) => c.contains('tmux -V')), isFalse);
      expect(
        client.execCommands.any((c) => c.contains('list-panes -a')),
        isFalse,
      );
      expect(client.execCommands.any((c) => c.contains('set-option')), isFalse);

      // 从快照解析 pane，并用 pane read 获取内容。
      expect(
        client.execCommands.any((c) => c.contains('herdr api snapshot')),
        isTrue,
      );
      expect(
        client.execCommands.any(
          (c) => c.contains(
            'herdr pane read w1:p1 --source recent --lines 120 --raw',
          ),
        ),
        isTrue,
      );

      // 显示特殊按键输入栏（SpecialKeysBar）（mutation 已启用）。
      // 不显示未连接横幅。
      expect(find.byType(SpecialKeysBar), findsOneWidget);
      expect(find.text('Not connected — viewing only'), findsNothing);

      // 显示 pane 内容
      expect(find.textContaining('hello'), findsWidgets);
      expect(find.textContaining('world'), findsWidgets);
    });
    testWidgets('实时轮询经由持久 shell（execPersistentCommands）获取'
        '（缺陷2: 绘制延迟的修复）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      // 实时轮询（--lines 120）经由 execPersistentWithExitCode
      // （FakeSshClient 记录在 execPersistentCommands 中）。
      expect(
        client.execPersistentCommands.any(
          (c) =>
              c.contains('herdr pane read w1:p1 --source recent --lines 120'),
        ),
        isTrue,
        reason: '缺陷2: herdr 的实时轮询应经由 persistent shell 获取',
      );
      // 内容正常显示（经由 persistent 时也保持异常分类）
      expect(find.textContaining('hello'), findsWidgets);
    });
    testWidgets('深层历史经由 exec 通道获取，行数与 scrollbackLines 一致'
        '（与 tmux 的 capturePane 对比、缺陷2 / 缺陷4）', (tester) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
          // 默认 scrollbackLines=10000 的请求行数（缺陷4: 与设置值一致）。
          'herdr pane read w1:p1 --source recent --lines 10000 --raw':
              'deep-0\ndeep-1\n',
        },
        settle: false,
      );

      // 进入滚动模式并加载深层历史
      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.loadHistoryForScrollForTesting();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      // 深层历史经由 exec 通道（execWithExitCode → execCommands）获取，
      // 请求行数与用户设置 scrollbackLines（默认 10000）一致。
      expect(
        client.execCommands.any(
          (c) =>
              c.contains('herdr pane read w1:p1 --source recent') &&
              c.contains('--lines 10000'),
        ),
        isTrue,
        reason:
            '缺陷2: 深层历史输出量大，应经由 exec 通道获取'
            '缺陷4: 深层历史的请求行数应与 scrollbackLines 一致',
      );
    });
    testWidgets(
      'sessionId disambiguates same-label workspaces (tmp w3/w4 pattern)',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'tmp',
          sessionId: 'w2',
          execOutputs: {
            'herdr api snapshot': kHerdrSameLabelSnapshotFixture,
            'herdr pane read': 'content from w2\n',
          },
          settle: false,
        );

        // sessionId 优先（id 一致 → label 一致 → 回退）:
        // 即使是同名标签 "tmp"，也解析出 w2 的 pane。
        expect(
          client.execCommands.any(
            (c) => c.contains(
              'herdr pane read w2:p1 --source recent --lines 120 --raw',
            ),
          ),
          isTrue,
        );
        // focused_workspace_id 是 w1，但 sessionId=w2，因此不读 w1:p1
        expect(
          client.execCommands.any(
            (c) => c.contains(
              'herdr pane read w1:p1 --source recent --lines 120 --raw',
            ),
          ),
          isFalse,
        );
        expect(find.textContaining('content from w2'), findsWidgets);
      },
    );
    testWidgets(
      'sessionId not in snapshot falls back to same-label workspace resolution',
      (tester) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'tmp',
          sessionId: 'w9', // 不存在的 ID → 回退到 label 一致
          execOutputs: {
            'herdr api snapshot': kHerdrSameLabelSnapshotFixture,
            'herdr pane read': 'content from fallback\n',
          },
          settle: false,
        );

        // sessionId 不存在时回退到 label 一致（首个 "tmp" workspace = w1）
        // （resolver 的 workspaceLabel 路径）。
        expect(
          client.execCommands.any(
            (c) => c.contains(
              'herdr pane read w1:p1 --source recent --lines 120 --raw',
            ),
          ),
          isTrue,
        );
        expect(find.textContaining('content from fallback'), findsWidgets);
      },
    );
    testWidgets(
      'legacy sessionId-null entry on empty snapshot shows the error and '
      'records diagnostic events (No herdr pane found root cause)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          // 从旧数据（sessionId: null）的 "tmp" 条目跳转过来的状态。
          sessionName: 'tmp',
          execOutputs: {
            // snapshot 中没有任何 workspace / pane（herdr 服务器为空）。
            'herdr api snapshot': kHerdrEmptySnapshotFixture,
          },
          settle: false,
        );

        // 通信错误面板显示“No herdr pane found for this workspace”
        expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);
        await tester.tap(find.byIcon(Icons.expand_more));
        await tester.pump();
        expect(
          find.textContaining('No herdr pane found', findRichText: true),
          findsWidgets,
        );

        // 诊断日志记录到环形缓冲区（[HerdrSwitch]）。
        final events = herdrSwitchEvents(tester);
        expect(
          events.any((e) => e.contains('resolve failed: no pane in snapshot')),
          isTrue,
          reason: '应记录 resolver 的解析失败原因（workspaces/panes 数量）',
        );
        expect(
          events.any(
            (e) => e.contains('initial resolve failed: no pane found'),
          ),
          isTrue,
          reason: '应记录初始解析失败（带请求的 sessionId/label）',
        );
      },
    );
    testWidgets(
      'snapshot fetch failure (HerdrCommandException) records diagnostic '
      'events with errorCode/exitCode (No herdr pane found root cause)',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'tmp',
          sessionId: 'w4',
          // `herdr api snapshot` 以 exit 1 失败（相当于 server-down、
          // 因 fake 的 stderr 为空字符串，错误为 "herdr command failed (exit code: 1)"）。
          execExitCodes: {'herdr api snapshot': 1},
          settle: false,
        );

        // 通信错误面板显示“No herdr pane found for this workspace”
        expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);
        await tester.tap(find.byIcon(Icons.expand_more));
        await tester.pump();
        expect(
          find.textContaining('No herdr pane found', findRichText: true),
          findsWidgets,
        );

        // 记录 catch 路径的诊断日志（异常类型 + errorCode + exitCode）。
        final events = herdrSwitchEvents(tester);
        expect(
          events.any(
            (e) =>
                e.contains('initial resolve failed: snapshot fetch error') &&
                e.contains('type=HerdrCommandException') &&
                e.contains('errorCode=<null>') &&
                e.contains('exitCode=1'),
          ),
          isTrue,
          reason: '应记录 HerdrCommandException 的类型、errorCode、exitCode',
        );
        expect(
          events.any(
            (e) => e.contains('initial resolve failed: no pane found'),
          ),
          isTrue,
          reason: '应记录最终归结为“No herdr pane found”',
        );
      },
    );
    testWidgets('snapshot fetch failure (HerdrTargetNotFoundException) records '
        'diagnostic events with kind/errorCode', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'tmp',
        sessionId: 'w4',
        // `herdr api snapshot` 返回结构化错误
        // `{"error":{"code":"workspace_not_found",...}}` 并以 exit 1 退出。
        execOutputs: {
          'herdr api snapshot':
              '{"error":{"code":"workspace_not_found","message":"no workspace"}}',
        },
        execExitCodes: {'herdr api snapshot': 1},
        settle: false,
      );

      expect(find.byKey(const Key('comm_error_panel')), findsOneWidget);
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      expect(
        find.textContaining('No herdr pane found', findRichText: true),
        findsWidgets,
      );

      final events = herdrSwitchEvents(tester);
      expect(
        events.any(
          (e) =>
              e.contains(
                'initial resolve failed: target not found in snapshot',
              ) &&
              e.contains('type=HerdrTargetNotFoundException') &&
              e.contains('kind=HerdrTargetNotFoundKind.workspace') &&
              e.contains('errorCode=workspace_not_found'),
        ),
        isTrue,
        reason: '应记录 HerdrTargetNotFoundException 的类型、kind、errorCode',
      );
    });
    testWidgets('uses an injected paneContentReader when provided', (
      tester,
    ) async {
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        initialPaneId: 'w1:p1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'injected content\n',
        },
        settle: false,
      );

      // 直接指定 pane ID 时不依赖快照直接 read
      expect(
        client.execCommands.any(
          (c) => c.contains(
            'herdr pane read w1:p1 --source recent --lines 120 --raw',
          ),
        ),
        isTrue,
      );
      expect(find.textContaining('injected content'), findsWidgets);
    });
  });
}
