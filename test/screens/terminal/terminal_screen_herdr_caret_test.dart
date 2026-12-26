import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot_reader.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/herdr_snapshot_fixtures.dart';
import 'helpers/herdr_layout_fixtures.dart';
import 'helpers/herdr_test_helpers.dart';
import 'helpers/herdr_experimental_settings.dart';

class _FakeHerdrCaretReader implements HerdrCaretSnapshotReader {
  _FakeHerdrCaretReader({this.snapshotOf});

  /// pane ID → caret snapshot（null 表示获取失败）。
  final HerdrCaretSnapshot? Function(String paneId)? snapshotOf;

  /// [read] 的调用次数。
  int calls = 0;

  @override
  Future<HerdrCaretSnapshot?> read({
    required String paneId,
    required int cols,
    required int rows,
  }) async {
    calls++;
    return snapshotOf?.call(paneId);
  }
}

/// caret snapshot 的简易构造函数（默认 frame 为 layout fixture 的 120x24）。
HerdrCaretSnapshot _caretAt({
  int? x = 5,
  int? y = 0,
  bool visible = true,
  String paneId = 'w1:p1',
  int frameWidth = 120,
  int frameHeight = 24,
}) => HerdrCaretSnapshot(
  x: x,
  y: y,
  visible: visible,
  shape: 1,
  frameWidth: frameWidth,
  frameHeight: frameHeight,
  protocolVersion: 17,
  paneId: paneId,
  capturedAt: DateTime(2025, 1, 1),
);

/// 绘制在 AnsiTextView 内的 MuxPod 侧光标（caret span 的 ColoredBox）。
Finder inTextViewCaret() => find.descendant(
  of: find.byType(AnsiTextView),
  matching: find.byWidgetPredicate(
    (w) => w is ColoredBox && w.color == DesignColors.primary,
  ),
);

/// caret 以 500ms 周期闪烁，因此存在性验证在 ON 相位进行。
/// 若在最近一个相位没找到，则推进 600ms 在 ON 相位再确认。
/// 返回值: 只要在任一相位被绘制就为 true。
Future<bool> caretSeen(WidgetTester tester) async {
  if (tester.any(inTextViewCaret())) return true;
  await tester.pump(const Duration(milliseconds: 600));
  return tester.any(inTextViewCaret());
}

void main() {
  group('TerminalScreen herdr caret (Phase 4)', () {
    testWidgets('设置关闭时不调用 caret reader，helper wire 也为 0 次', (tester) async {
      // 即使传入注入 fake，设置关闭（默认）时既不调用也无副作用
      // （enabled 门控）。production manager（uname/sha256sum/
      // helper 执行）也不会构建，因此 wire 调用为 0 次。
      final caretReader = _FakeHerdrCaretReader(snapshotOf: (_) => _caretAt());
      final client = await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        // 设置关闭（默认）时实验开关为 false。
        execOutputs: {
          'herdr api snapshot': kHerdrSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        herdrCaretReader: caretReader,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(caretReader.calls, 0, reason: '设置关闭时不应调用 caret reader');

      // helper wire（uname / sha256sum / helper 执行 / chmod / status）
      // 完全不执行（关闭时无额外副作用）。
      expect(
        client.execCommands.any(
          (c) =>
              c.contains('uname') ||
              c.contains('sha256sum') ||
              c.contains('herdr-caret-helper') ||
              c.contains('chmod') ||
              c.contains('herdr status'),
        ),
        isFalse,
        reason: '设置关闭时 caret helper 相关的 wire 调用应为 0 次',
      );

      // 外观（原有行为）不变: 显示正常的 pane 内容。
      expect(find.textContaining('content'), findsWidgets);
    });

    testWidgets('caret 成功时首次滚动目标为 caret 位置', (tester) async {
      // 300 行历史 + 150 行 pane。若 caret y=0（可见帧最上一行），
      // scrollToCaret 会居中滚动到内容中部附近，与末尾回退
      // （scrollToBottom）滚动到的位置明显不同。
      final caretReader = _FakeHerdrCaretReader(
        snapshotOf: (_) =>
            _caretAt(x: 5, y: 0, frameWidth: 120, frameHeight: 150),
      );
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: caretOnSettings,
        execOutputs: {
          'herdr api snapshot': kHerdrTallLayoutSnapshotFixture,
          'herdr pane read': List.generate(300, (i) => 'content-$i').join('\n'),
        },
        herdrCaretReader: caretReader,
        settle: false,
      );
      expect(
        caretReader.calls,
        greaterThan(0),
        reason: '设置开启时应调用 caret reader',
      );

      // 首次收到内容（_applyUpdate → _scrollToCaret → 100ms 延迟）
      await tester.pump(const Duration(milliseconds: 100));
      // 消化 scrollToCaret 的 animateTo(300ms)
      await tester.pump(const Duration(milliseconds: 500));

      final scrollable = find.descendant(
        of: find.byType(AnsiTextView),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(
        position.maxScrollExtent,
        greaterThan(0),
        reason: '内容应超出视口并处于可滚动状态',
      );
      expect(
        position.pixels,
        greaterThan(0),
        reason: '已滚动到 caret 位置，但不应跳到左上角（开头）',
      );
      expect(
        position.pixels,
        lessThan(position.maxScrollExtent * 0.9),
        reason: 'caret 成功时应滚动到 caret 位置（居中）而不是末尾',
      );

      // 可见 caret 会（blink ON 相位）被绘制。
      expect(await caretSeen(tester), isTrue, reason: '应绘制可见 caret');
    });

    testWidgets('visible=false（观测到 cursor:null）时不绘制光标', (tester) async {
      // visible=false / 位置未知的场景: 不回退到原有的 cursorX/cursorY（固定 0,0），
      // 也不绘制 MuxPod 侧光标。
      final caretReader = _FakeHerdrCaretReader(
        snapshotOf: (_) => _caretAt(x: null, y: null, visible: false),
      );
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: caretOnSettings,
        execOutputs: {
          'herdr api snapshot': kHerdrLargeLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        herdrCaretReader: caretReader,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 确认在 blink 的 ON/OFF 两个相位都不绘制。
      expect(inTextViewCaret(), findsNothing, reason: 'visible=false 时不应绘制光标');
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        inTextViewCaret(),
        findsNothing,
        reason: 'visible=false 时不应绘制光标（blink ON 相位）',
      );
    });

    testWidgets('caret 获取失败时回退到末尾（scrollToBottom）', (tester) async {
      // reader 返回 null（获取失败、不支持的环境）时按原行为滚到末尾。
      // （用与 caret 成功测试相同的 tall fixture / 300 行，确认落到末尾）
      final caretReader = _FakeHerdrCaretReader(snapshotOf: (_) => null);
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: caretOnSettings,
        execOutputs: {
          'herdr api snapshot': kHerdrTallLayoutSnapshotFixture,
          'herdr pane read': List.generate(300, (i) => 'content-$i').join('\n'),
        },
        herdrCaretReader: caretReader,
        settle: false,
      );

      await tester.pump(const Duration(milliseconds: 100));
      // 消化 scrollToBottom 的 animateTo(300ms)
      await tester.pump(const Duration(milliseconds: 500));

      final scrollable = find.descendant(
        of: find.byType(AnsiTextView),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(
        position.maxScrollExtent,
        greaterThan(0),
        reason: '内容应超出视口并处于可滚动状态',
      );
      expect(
        position.pixels,
        closeTo(position.maxScrollExtent, 1.0),
        reason: '获取失败时应回退到末尾（相当于 scrollToBottom）',
      );
    });

    testWidgets('切换 pane 后不显示旧 pane 的 caret', (tester) async {
      // w1:p1 为可见 caret，w1:p2 为获取失败（null）的 fake。
      final caretReader = _FakeHerdrCaretReader(
        snapshotOf: (paneId) => paneId == 'w1:p1' ? _caretAt(x: 5, y: 0) : null,
      );
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        connection: herdrConnection(),
        sessionName: 'lab-ws1',
        settings: caretOnSettings,
        execOutputs: {
          'herdr api snapshot': kHerdrTwoPaneLayoutSnapshotFixture,
          'herdr pane read': 'content\n',
        },
        herdrCaretReader: caretReader,
        settle: false,
      );
      await tester.pump(const Duration(milliseconds: 100));

      // 切换前: w1:p1 的 caret（blink ON 相位）已被绘制。
      expect(await caretSeen(tester), isTrue, reason: '切换前应绘制 w1:p1 的 caret');

      // 切换 pane（显示对象改为 w1:p2）。界面侧会比对显示中的 paneId 与帧的
      // 同一性（_isCurrentHerdrTarget），并丢弃旧 pane 的 caret。
      final dynamic state = tester.state(find.byType(TerminalScreen));
      state.switchHerdrTargetForTesting('w1:p2');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 500));

      // 在 blink 的 ON/OFF 两个相位都不绘制旧 caret。
      expect(
        inTextViewCaret(),
        findsNothing,
        reason: '切换 pane 后不应显示旧 pane 的 caret',
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        inTextViewCaret(),
        findsNothing,
        reason: '切换 pane 后不应显示旧 pane 的 caret（blink ON 相位）',
      );
      // w1:p2 的内容继续显示（caret 失败不影响显示）。
      expect(find.textContaining('content'), findsWidgets);
    });

    // 既有“Herdr 滚动到末尾”测试作为设置关闭（默认）的回归
    // 由上述“首次收到内容时对齐末尾”保持。

    group('herdr status 获取的共享门控（herdr OSC 8 超链接实验功能）', () {
      testWidgets('caret 与 hyperlinks 都关闭（默认）时 status 获取的 SSH 为 0 次', (
        tester,
      ) async {
        // 用与既有 caret 测试相同的默认设置（两个开关都关闭），
        // 固定 hyperlinks 侧新增门控（_ensureStatusForHyperlinksIfNeeded）
        // 不会产生额外 SSH 执行的回归测试。
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          client.execCommands.any((c) => c.contains('herdr status')),
          isFalse,
          reason: 'caret 与 hyperlinks 都关闭期间，status 获取的 SSH 应为 0 次',
        );
      });

      testWidgets('hyperlinks 开启、caret 关闭时也通过 single-flight 获取 status 1 次', (
        tester,
      ) async {
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: hyperlinksOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          client.execCommands.where((c) => c.contains('herdr status')).length,
          1,
          reason:
              'hyperlinks 开启时即使 caret 关闭，也会执行 1 次 status 获取（HerdrCaretComposer.'
              'ensureStatus 的 single-flight）',
        );
      });

      testWidgets('caret 与 hyperlinks 都开启时 status 获取也合并为 1 次', (tester) async {
        // setupProduction（caret 侧）与 hyperlinks 侧的启动都走同一个
        // HerdrCaretComposer.ensureStatus 的 single-flight，
        // 因此两者都开启时 herdr status 的 SSH 执行不会重复。
        final client = await TerminalTestScaffold.pumpTerminalScreen(
          tester,
          connection: herdrConnection(),
          sessionName: 'lab-ws1',
          settings: bothOnSettings,
          execOutputs: {
            'herdr api snapshot': kHerdrSnapshotFixture,
            'herdr pane read': 'content\n',
          },
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          client.execCommands.where((c) => c.contains('herdr status')).length,
          1,
          reason: 'caret 与 hyperlinks 都开启时，status 获取的 SSH 应合并为 1 次',
        );
        // installer 部署确认（uname 等）的共享在该集成测试环境中
        // 因 HerdrCaretHelperManifest.load()（经 rootBundle 读取资源）
        // 无法到达，所以无法在保持 0 次的情况下验证（实测: uname -s 为 0 次）。
        // installer 共享（ensureInstaller 的 memo / single-flight）
        // 在 herdr_caret_composer_test.dart 的
        // “HerdrCaretComposer.ensureInstaller”group 中，通过不经过 manifest.load() 的
        // 直接调用来验证。
      });
    });
  });
}
