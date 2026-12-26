import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';

void main() {
  group('TerminalScreen herdr mutation enabled (T13)', () {
    testWidgets('mutation UI is enabled: SpecialKeysBar shown, '
        'no disconnected banner', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'hello\n',
        },
        settle: false,
      );

      // Q-02/T13：herdr 同样启用 mutation UI。
      // 不显示未连接横幅（H6 的 opt-in 已废弃）。
      expect(find.byType(SpecialKeysBar), findsOneWidget);
      expect(find.text('Not connected — viewing only'), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets(
      'special key tap routes accepted keys via PaneKeyMap to send-keys '
      '(Q-07 ①)',
      (tester) async {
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

        // ESC（接受键）→ `herdr pane send-keys w1:p1 Escape`
        await tester.tap(find.text('ESC'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          client.execCommands.any(
            (c) => c == 'herdr pane send-keys w1:p1 Escape',
          ),
          isTrue,
          reason: '接受键（ESC）应通过 PaneKeyMap 经 send-keys 发送',
        );

        // 推进键浮层 1500ms 定时器直至完成，确保干净结束。
        await tester.pump(const Duration(milliseconds: 1500));
      },
    );

    testWidgets(
      'special key tap routes rejected keys via PaneKeyMap to send-text '
      'escape (Q-07 ②)',
      (tester) async {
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

        // PgUp（拒绝键）→ `herdr pane send-text w1:p1` + `\x1b[5~`
        await tester.tap(find.text('PgUp'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          client.execCommands.any(
            (c) =>
                c.startsWith('herdr pane send-text w1:p1') &&
                c.contains(r'\x1b[5~'),
          ),
          isTrue,
          reason: '拒绝键（PgUp）应通过 send-text 发送转义序列',
        );

        await tester.pump(const Duration(milliseconds: 1500));
      },
    );

    testWidgets(
      'special key tap routes control characters via PaneKeyMap to send-text '
      '(Q-07 ③)',
      (tester) async {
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

        // C-d（制御文字）→ `herdr pane send-text w1:p1` + 0x04
        //（`sendSpecialKeyForTesting` 与 SpecialKeysBar 点击最终到达的
        // `_sendSpecialKeyWithOverlay` → `_sendSpecialKey` 是同一路径）。
        final dynamic state = tester.state(find.byType(TerminalScreen));
        state.sendSpecialKeyForTesting('C-d');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          client.execCommands.any(
            (c) =>
                c.startsWith('herdr pane send-text w1:p1') &&
                c.contains(r'\x04'),
          ),
          isTrue,
          reason: '控制字符（C-d）应通过 send-text 直接发送该控制字符',
        );

        await tester.pump(const Duration(milliseconds: 1500));
      },
    );

    testWidgets(
      'defensive invalid_key notification is shown when send-keys rejects a key',
      (tester) async {
        await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          // send-keys 以 `invalid_key` 拒绝未知键名（防御路径、R9）。
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'hello\n',
            'herdr pane send-keys w1:p1 UnknownKey123':
                '{"error":{"code":"invalid_key","message":"unsupported key"}}',
          },
          execExitCodes: {'herdr pane send-keys w1:p1 UnknownKey123': 1},
          settle: false,
        );

        final dynamic state = tester.state(find.byType(TerminalScreen));
        state.sendSpecialKeyForTesting('UnknownKey123');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.text('This key could not be sent via herdr'),
          findsOneWidget,
          reason: 'invalid_key 会被防御性地通过 SnackBar 提示',
        );

        // 推进到 SnackBar 自动关闭（4s）以消费 pending timer。
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 750));
      },
    );
  });
}
