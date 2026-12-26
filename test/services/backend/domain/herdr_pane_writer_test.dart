import 'package:flutter_muxpod/services/backend/backend_adapter.dart';
import 'package:flutter_muxpod/services/backend/domain/herdr_pane_writer.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_writer.dart';
import 'package:flutter_muxpod/services/backend/domain/wheel_encoder.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/command/command_result.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

// T7/T13/T14/T15: HerdrPaneWriter 的单元测试。
// - Phase 2（T13）翻转 capability，解禁 mutation。
//   `copyMode` / `absoluteResize` 按设计为 false（herdr 没有 copy-mode、
//   resize 只支持相对分数 Q-04）。`imageTransfer` 在 T15 翻转为 true
//   （SFTP 在 provider 侧、路径注入走 pasteText = send-text）。
// - sendKey 按 PaneKeyMap 的发送路径（Q-07）分为 3 条路径:
//   ①受理键 → send-keys / ②拒绝键 → send-text + 转义 /
//   ③控制字符 → send-text + 控制字符。
// - mutation 方法委托给 HerdrAdapter（_execMutation）。
// - resizePane 把 `changed:false`（分割边界外）作为 PaneOperationNoopException
//   （soft 失败、信息通知）通知（T14、S4）。
// - focusPaneDirection 把 `changed:false` + `reason:"no_neighbor"`（无相邻）
//   作为 PaneOperationNoopException 通知（T20a、S4 的 no_neighbor 补充）。

void main() {
  late _FakeBackend backend;
  late HerdrPaneWriter writer;

  setUp(() {
    backend = _FakeBackend();
    writer = HerdrPaneWriter(HerdrAdapter(backend));
  });

  group('HerdrPaneWriter', () {
    test('capabilities: Phase 2 解禁 mutation（Q-02/Q-07、T13/T15）', () {
      final caps = writer.capabilities;
      expect(caps.sendText, isTrue);
      expect(caps.sendKeys, isTrue);
      expect(caps.focus, isTrue);
      expect(caps.split, isTrue);
      expect(caps.close, isTrue);
      expect(caps.rename, isTrue);
      expect(caps.zoom, isTrue);
      expect(caps.resize, isTrue);
      expect(caps.paste, isTrue);
      expect(caps.workspaceCrud, isTrue);
      expect(caps.tabCrud, isTrue);
      // 图片传输在 T15 解禁（SFTP 在 provider、路径注入走 pasteText）。
      expect(caps.imageTransfer, isTrue);
      // 按设计为 false（herdr 没有 copy-mode、resize 只支持相对值）。
      expect(caps.copyMode, isFalse);
      expect(caps.absoluteResize, isFalse);
      // SGR 1006 滚轮发送在 Phase 0 实测（B2）中 PASS → true（D11 门禁）。
      expect(caps.wheelSend, isTrue);
    });

    test('mapSpecialKey: 返回 PaneKeyMap 的全部按键发送路径（Q-07）', () {
      expect(writer.mapSpecialKey('Enter'), isA<HerdrKeyRouteSendKeys>());
      expect(writer.mapSpecialKey('F5'), isA<HerdrKeyRouteSendKeys>());
      expect(writer.mapSpecialKey('Home'), isA<HerdrKeyRouteSendTextEscape>());
      expect(writer.mapSpecialKey('C-d'), isA<HerdrKeyRouteSendTextControl>());
    });

    test('sendText: 委托给 send-text 命令', () async {
      await writer.sendText('w1:p1', 'hello');
      expect(backend.commands.single, 'herdr pane send-text w1:p1 \'hello\'');
    });

    test('sendKey: 受理键用 send-keys 发送', () async {
      await writer.sendKey('w1:p1', 'Enter');
      expect(backend.commands.single, 'herdr pane send-keys w1:p1 Enter');
    });

    test('sendKey: 拒绝键用 send-text 发送转义序列', () async {
      await writer.sendKey('w1:p1', 'Home');
      expect(backend.commands.single, contains('herdr pane send-text w1:p1'));
      // 转义序列用 ANSI-C quoting（$'...'）发送
      expect(backend.commands.single, contains(r'\x1b[H'));
    });

    test('sendKey: 控制字符用 send-text 发送控制字符本身', () async {
      await writer.sendKey('w1:p1', 'C-d');
      expect(backend.commands.single, contains('herdr pane send-text w1:p1'));
      // 控制字符用 ANSI-C quoting（$'...'）的 \x04 字面量发送
      expect(backend.commands.single, contains(r'\x04'));
    });

    test('sendText: 有输入 shell 时以 fire-and-forget（sendNoWait）发送'
        '（缺陷2: 从串行化队列中排除）', () async {
      final sent = <String>[];
      backend.fakeInputTransport = _FakeInputTransport(
        onSend: sent.add,
        started: true,
      );

      await writer.sendText('w1:p1', 'hello');

      // 不走 exec 通道（commands），而是立即发送到输入 shell。
      expect(
        backend.commands,
        isEmpty,
        reason: '缺陷2: 有输入 shell 时 sendText 不应调用 exec',
      );
      expect(sent.single, 'herdr pane send-text w1:p1 \'hello\'');
    });

    test('sendKey: 有输入 shell 时受理键也以 fire-and-forget（sendNoWait）发送', () async {
      final sent = <String>[];
      backend.fakeInputTransport = _FakeInputTransport(
        onSend: sent.add,
        started: true,
      );

      await writer.sendKey('w1:p1', 'Enter');

      expect(backend.commands, isEmpty);
      expect(sent.single, 'herdr pane send-keys w1:p1 Enter');
    });

    test('sendText: 没有输入 shell 时回退到 exec 通道', () async {
      backend.fakeInputTransport = null;

      await writer.sendText('w1:p1', 'hello');

      expect(backend.commands.single, 'herdr pane send-text w1:p1 \'hello\'');
    });

    test('focusPaneDirection: 委托给 pane focus', () async {
      await writer.focusPaneDirection('w1:p1', 'right');
      expect(
        backend.commands.single,
        'herdr pane focus --direction right --pane w1:p1',
      );
    });

    test('focusPaneDirection: changed:false（no_neighbor、无相邻）时 '
        '抛出 PaneOperationNoopException（S4/T20）', () async {
      // T0 实测 5-b: focus 的 soft 失败（changed:false + reason:no_neighbor）。
      backend.execWithExitCodeResult = (
        stdout:
            '{"id":"cli:pane:focus","result":{"focus":{'
            '"changed":false,"focused_pane_id":"w1:p1",'
            '"layout":{"area":{"x":0,"y":0,"width":80,"height":24},'
            '"focused_pane_id":"w1:p1","panes":[],"splits":[],'
            '"tab_id":"w1:t1","workspace_id":"w1","zoomed":false},'
            '"reason":"no_neighbor","source_pane_id":"w1:p1"},'
            '"type":"pane_focus_direction"}}',
        stderr: '',
        exitCode: 0,
      );
      await expectLater(
        writer.focusPaneDirection('w1:p1', 'right'),
        throwsA(
          isA<PaneOperationNoopException>()
              .having((e) => e.operation, 'operation', 'focusPaneDirection')
              .having((e) => e.reason, 'reason', 'no_neighbor'),
        ),
      );
    });

    test('focusPaneDirection: changed:true（layout 响应）时无异常', () async {
      // T0 实测 5-b 的成功系（无 reason、含 layout）→ 不属于 soft 失败。
      backend.execWithExitCodeResult = (
        stdout:
            '{"id":"cli:pane:focus","result":{"focus":{'
            '"changed":true,"focused_pane_id":"w1:p2",'
            '"layout":{"area":{"x":0,"y":0,"width":80,"height":24},'
            '"focused_pane_id":"w1:p2","panes":[],"splits":[],'
            '"tab_id":"w1:t1","workspace_id":"w1","zoomed":false},'
            '"reason":null,"source_pane_id":"w1:p1"},'
            '"type":"pane_focus_direction"}}',
        stderr: '',
        exitCode: 0,
      );
      await writer.focusPaneDirection('w1:p1', 'right');
      // 无异常（不 throw）、命令只发出 1 次。
      expect(
        backend.commands.single,
        'herdr pane focus --direction right --pane w1:p1',
      );
    });

    test('splitPane: 委托给 pane split（带 ratio/cwd）', () async {
      await writer.splitPane('w1:p1', 'right', ratio: 0.5, cwd: '/tmp');
      expect(
        backend.commands.single,
        'herdr pane split w1:p1 --direction right --ratio 0.5 --cwd \'/tmp\'',
      );
    });

    test('closePane: 委托给 pane close（破坏性 close 的唯一路径、Q-03）', () async {
      await writer.closePane('w1:p1');
      expect(backend.commands.single, 'herdr pane close w1:p1');
    });

    test('renamePane: 委托给 pane rename', () async {
      await writer.renamePane('w1:p1', 'new label');
      expect(backend.commands.single, 'herdr pane rename w1:p1 \'new label\'');
    });

    test('zoomPane: 委托给 pane zoom（带 mode）', () async {
      await writer.zoomPane('w1:p1', mode: 'toggle');
      expect(backend.commands.single, 'herdr pane zoom --pane w1:p1 --toggle');
    });

    test('resizePane: 委托给 pane resize（相对分数、Q-04）', () async {
      await writer.resizePane('w1:p1', 'right', 0.1);
      expect(
        backend.commands.single,
        'herdr pane resize --direction right --amount 0.1 --pane w1:p1',
      );
    });

    test(
      'resizePane: changed:false（分割边界外）时抛出 PaneOperationNoopException',
      () async {
        // 返回无 layout 响应、changed:false（T0 实测 4-b 的分割边界外）。
        backend.execWithExitCodeResult = (
          stdout:
              '{"result":{"resize":{"changed":false,"reason":"unchanged",'
              '"layout":{"area":{"x":0,"y":0,"width":80,"height":24},'
              '"focused_pane_id":"w1:p1","panes":[],"splits":[],'
              '"tab_id":"w1:t1","workspace_id":"w1","zoomed":false}},'
              '"type":"pane_resize"}}',
          stderr: '',
          exitCode: 0,
        );
        await expectLater(
          writer.resizePane('w1:p1', 'right', 0.1),
          throwsA(
            isA<PaneOperationNoopException>()
                .having((e) => e.operation, 'operation', 'resizePane')
                .having((e) => e.reason, 'reason', 'unchanged'),
          ),
        );
      },
    );

    test('pasteText: 用 send-text 粘贴多行（Q-06）', () async {
      await writer.pasteText('w1:p1', 'a\nb');
      expect(
        backend.commands.single,
        contains(r"herdr pane send-text w1:p1 $'a\x0ab'"),
      );
    });

    test('sendScroll: kind=wheel 用 send-text 完全一致地发送 SGR', () async {
      await writer.sendScroll(
        'w1:p1',
        kind: ScrollSendKind.wheel,
        up: true,
        ticks: 1,
      );
      expect(
        backend.commands.single,
        r"herdr pane send-text w1:p1 $'\x1b[<64;1;1M'",
      );
    });

    test('sendScroll: kind=wheel 向下滚动把 ESC[<65;1;1M 串联 ticks 个', () async {
      await writer.sendScroll(
        'w1:p1',
        kind: ScrollSendKind.wheel,
        up: false,
        ticks: 8,
      );
      expect(
        backend.commands.single,
        "herdr pane send-text w1:p1 "
        r"$'\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M"
        r"\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M'",
      );
    });

    test('sendScroll: kind=key 用 send-text 完全一致地发送 PgUp/PgDn', () async {
      await writer.sendScroll(
        'w1:p1',
        kind: ScrollSendKind.key,
        up: true,
        ticks: 1,
      );
      await writer.sendScroll(
        'w1:p1',
        kind: ScrollSendKind.key,
        up: false,
        ticks: 1,
      );
      expect(backend.commands, hasLength(2));
      expect(backend.commands[0], r"herdr pane send-text w1:p1 $'\x1b[5~'");
      expect(backend.commands[1], r"herdr pane send-text w1:p1 $'\x1b[6~'");
    });

    test('createTab: 委托给 tab create（Q-05）', () async {
      await writer.createTab('w1');
      expect(backend.commands.single, 'herdr tab create --workspace w1');
    });

    test('createTab: 把 label 与 focus 透传给 tab create（Q-05）', () async {
      await writer.createTab('w1', label: 'logs', focus: true);
      expect(
        backend.commands.single,
        "herdr tab create --workspace w1 --label 'logs' --focus",
      );
    });

    test('closeTab: 委托给 tab close（Q-05）', () async {
      await writer.closeTab('w1:t1');
      expect(backend.commands.single, 'herdr tab close w1:t1');
    });

    test('renameTab: 委托给 tab rename（Q-05）', () async {
      await writer.renameTab('w1:t1', 'my tab');
      expect(backend.commands.single, "herdr tab rename w1:t1 'my tab'");
    });

    test('focusTab: 委托给 tab focus（Q-05）', () async {
      await writer.focusTab('w1:t1');
      expect(backend.commands.single, 'herdr tab focus w1:t1');
    });

    test('createWorkspace: 委托给 workspace create（Q-05）', () async {
      await writer.createWorkspace('api');
      expect(backend.commands.single, "herdr workspace create --label 'api'");
    });

    test('closeWorkspace: 委托给 workspace close（Q-05）', () async {
      await writer.closeWorkspace('w1');
      expect(backend.commands.single, 'herdr workspace close w1');
    });

    test('renameWorkspace: 委托给 workspace rename（Q-05）', () async {
      await writer.renameWorkspace('w1', 'my ws');
      expect(backend.commands.single, "herdr workspace rename w1 'my ws'");
    });

    test('focusWorkspace: 委托给 workspace focus（Q-05）', () async {
      await writer.focusWorkspace('w1');
      expect(backend.commands.single, 'herdr workspace focus w1');
    });

    test('不支持的操作抛出 UnsupportedPaneOperationException', () {
      // 不支持的方法同步 throw（调用方用 try/catch 捕获）。
      // selectPane: herdr 没有 `pane focus --pane <target>` 直接激活
      // 命令，因此不支持（OQ1、用方向 focus + edges 反复代替）。
      expect(
        () => writer.selectPane('w1:p1'),
        throwsA(
          isA<UnsupportedPaneOperationException>()
              .having((e) => e.backend, 'backend', 'herdr')
              .having((e) => e.operation, 'operation', 'selectPane'),
        ),
      );
      // imageTransfer: T15 中 capability 为 true，但 interface 方法
      // 不带 paneId，因此不会被直接调用（实际路径是 _injectImagePath →
      // pasteText = send-text）。用带类型的异常显式表示。
      expect(
        () => writer.imageTransfer('/tmp/a.png'),
        throwsA(
          isA<UnsupportedPaneOperationException>().having(
            (e) => e.operation,
            'operation',
            'imageTransfer',
          ),
        ),
      );
    });
  });
}

/// 记录用的 fake [BackendAdapter]。`_execMutation` 以 rc=0 / stdout 为空成功。
class _FakeBackend implements BackendAdapter {
  final List<String> commands = [];

  /// 输入专用的持久 shell（用于验证 fire-and-forget 发送）。
  BackendInputTransport? fakeInputTransport;

  /// 该值非 null 时 `execWithExitCode` 返回此结果
  /// （用于 `changed:false` 响应的测试）。
  ({String stdout, String stderr, int? exitCode})? execWithExitCodeResult;

  @override
  bool get isConnected => true;

  @override
  String? get userExecutablePath => null;

  @override
  BackendInputTransport? get inputTransport => fakeInputTransport;

  @override
  void Function()? get onInputTransportRebooted => null;

  @override
  set onInputTransportRebooted(void Function()? value) {}

  @override
  Future<void> restartInputTransport() async {}

  @override
  Future<CommandResult> execute(CommandRequest request) async {
    commands.add(request.command);
    final result =
        execWithExitCodeResult ?? (stdout: '', stderr: '', exitCode: 0);
    return CommandResult(
      stdout: result.stdout,
      stderr: result.stderr,
      exitCode: result.exitCode,
      outputSeparation: CommandOutputSeparation.separated,
      actualTransport: CommandTransport.ephemeral,
    );
  }

  @override
  void write(String data) {}
}

/// 记录用的 fake [BackendInputTransport]。
class _FakeInputTransport implements BackendInputTransport {
  _FakeInputTransport({required this.onSend, required this.started});

  final void Function(String command) onSend;
  final bool started;

  @override
  bool get isStarted => started;

  @override
  void sendNoWait(String data) => onSend(data);
}
