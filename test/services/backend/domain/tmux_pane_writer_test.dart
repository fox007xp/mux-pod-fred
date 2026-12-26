import 'package:flutter_muxpod/services/backend/domain/pane_writer.dart';
import 'package:flutter_muxpod/services/backend/domain/tmux_pane_writer.dart';
import 'package:flutter_muxpod/services/backend/domain/wheel_encoder.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/command/command_result.dart';
import 'package:flutter_muxpod/services/tmux/commands/layout.dart'
    show SplitDirection;
import 'package:flutter_muxpod/services/tmux/tmux_command_executor.dart';
import 'package:flutter_muxpod/services/tmux/tmux_contract.dart';
import 'package:flutter_test/flutter_test.dart';

// T6：TmuxPaneWriter 单元测试。
// - 用记录型 fake 验证对原有 tmuxFacade（TmuxContract）调用的委托
//  （保证向后兼容、命令字符串不变）。
// - 尚未接线的接口方法（Phase 2 引入）抛 UnsupportedPaneOperationException。

void main() {
  group('TmuxPaneWriter', () {
    test('capabilities：tmux 具备全部操作能力', () {
      final writer = TmuxPaneWriter(_FakeTmuxContract(), _FakeExecutor());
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
      expect(caps.copyMode, isTrue);
      expect(caps.imageTransfer, isTrue);
      expect(caps.workspaceCrud, isTrue);
      expect(caps.tabCrud, isTrue);
      expect(caps.absoluteResize, isTrue);
      // SGR 1006 滚轮发送在 Phase 0 实测（B1）中通过 → true（D11 门槛）。
      expect(caps.wheelSend, isTrue);
    });

    test('mapSpecialKey：tmux 返回同键名的 send-keys 发送路径', () {
      final writer = TmuxPaneWriter(_FakeTmuxContract(), _FakeExecutor());
      final route = writer.mapSpecialKey('Home');
      expect(route, isA<HerdrKeyRouteSendKeys>());
      expect((route as HerdrKeyRouteSendKeys).keyName, 'Home');
    });

    test('sendText：以字面量模式委托给 send-keys（相当于原 _sendKeyData）', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendText('%0', 'hello');

      expect(facade.sendKeysNoWaitCalls, hasLength(1));
      final call = facade.sendKeysNoWaitCalls.single;
      expect(call.$1, '%0');
      expect(call.$2, 'hello');
      expect(call.$3, isTrue, reason: '文本按字面量发送（-l）');
    });

    test('sendKey：以非字面量模式委托给 send-keys（相当于原 _sendSpecialKey）', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendKey('%0', 'Escape');

      final call = facade.sendKeysNoWaitCalls.single;
      expect(call.$2, 'Escape');
      expect(call.$3, isFalse, reason: '特殊键按非字面量发送');
    });

    test('selectPane：委托给 facade.selectPane（相当于原 _selectPane）', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.selectPane('%1');

      expect(facade.selectPaneIds, ['%1']);
    });

    test('splitPane：把方向转换为 right→水平 / down→垂直 后委托', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());

      await writer.splitPane('%0', 'right');
      await writer.splitPane('%0', 'down', ratio: 0.5, cwd: '/tmp');

      expect(facade.splitCalls, hasLength(2));
      expect(facade.splitCalls[0].$2, SplitDirection.horizontal);
      expect(facade.splitCalls[0].$3, isNull, reason: '未指定 ratio 时不带 -p');
      expect(facade.splitCalls[1].$2, SplitDirection.vertical);
      expect(facade.splitCalls[1].$3, 50, reason: 'ratio 0.5 → -p 50');
      expect(facade.splitCalls[1].$4, '/tmp');
    });

    test('closePane：委托给 killPane（相当于原 _killPane）', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.closePane('%0');

      expect(facade.killPaneIds, ['%0']);
    });

    test('pasteText：委托给 pasteText（相当于原 _sendMultilineText）', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.pasteText('%0', 'a\nb');

      expect(facade.pasteCalls.single.$1, '%0');
      expect(facade.pasteCalls.single.$2, 'a\nb');
    });

    test('sendScroll：kind=wheel 时以 literal:true 委托发送 SGR 序列', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendScroll(
        '%0',
        kind: ScrollSendKind.wheel,
        up: true,
        ticks: 1,
      );

      expect(facade.sendKeysNoWaitCalls, hasLength(1));
      final call = facade.sendKeysNoWaitCalls.single;
      expect(call.$1, '%0');
      expect(call.$2, '\x1b[<64;1;1M');
      expect(call.$3, isTrue, reason: 'SGR 序列按字面量透传（send-keys -l）');
    });

    test('sendScroll：kind=wheel 向下滚动会拼接 ticks 个 ESC[<65;1;1M', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendScroll(
        '%0',
        kind: ScrollSendKind.wheel,
        up: false,
        ticks: 8,
      );

      final call = facade.sendKeysNoWaitCalls.single;
      expect(
        call.$2,
        '\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M'
        '\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M\x1b[<65;1;1M',
      );
      expect(call.$3, isTrue);
    });

    test('sendScroll：kind=key 时以 literal:true 委托发送 PgUp/PgDn', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendScroll(
        '%0',
        kind: ScrollSendKind.key,
        up: true,
        ticks: 1,
      );
      await writer.sendScroll(
        '%0',
        kind: ScrollSendKind.key,
        up: false,
        ticks: 1,
      );

      expect(facade.sendKeysNoWaitCalls, hasLength(2));
      expect(facade.sendKeysNoWaitCalls[0].$2, '\x1b[5~');
      expect(facade.sendKeysNoWaitCalls[1].$2, '\x1b[6~');
      expect(facade.sendKeysNoWaitCalls[0].$3, isTrue);
      expect(facade.sendKeysNoWaitCalls[1].$3, isTrue);
    });

    test('resizePaneAbsolute：委托 tmux 特有的绝对尺寸调整', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.resizePaneAbsolute('%0', cols: 120, rows: 40);

      final call = facade.resizePaneCalls.single;
      expect(call.$1, '%0');
      expect(call.$2, 120);
      expect(call.$3, 40);
    });

    test('sendBracketedPaste：委托 tmux 特有的 bracketed paste', () async {
      final facade = _FakeTmuxContract();
      final writer = TmuxPaneWriter(facade, _FakeExecutor());
      await writer.sendBracketedPaste(
        paneId: '%0',
        path: '/tmp/a.png',
        bracketedPaste: true,
        autoEnter: true,
      );

      final call = facade.bracketedPasteCalls.single;
      expect(call.$1, '%0');
      expect(call.$2, '/tmp/a.png');
      expect(call.$3, isTrue);
      expect(call.$4, isTrue);
    });

    test('未接入的操作抛 UnsupportedPaneOperationException', () {
      final writer = TmuxPaneWriter(_FakeTmuxContract(), _FakeExecutor());
      // 未接线方法同步抛异常（与 `_Phase0PaneWriter` 相同的失败策略，
      // 调用方用 try/catch 捕获）。
      expect(
        () => writer.focusPaneDirection('%0', 'right'),
        throwsA(
          isA<UnsupportedPaneOperationException>()
              .having((e) => e.backend, 'backend', 'tmux')
              .having((e) => e.operation, 'operation', 'focusPaneDirection'),
        ),
      );
      expect(
        () => writer.zoomPane('%0'),
        throwsA(isA<UnsupportedPaneOperationException>()),
      );
      expect(
        () => writer.resizePane('%0', 'right', 0.1),
        throwsA(isA<UnsupportedPaneOperationException>()),
      );
      expect(
        () => writer.imageTransfer('/tmp/a.png'),
        throwsA(isA<UnsupportedPaneOperationException>()),
      );
    });
  });
}

/// 记录调用的 fake [TmuxContract]。只显式 override 需要观测的方法，
/// 其余通过 `noSuchMethod` 兜底（与 `_Phase0PaneWriter` 相同的模式）。
class _FakeTmuxContract implements TmuxContract {
  final List<(String, String, bool)> sendKeysNoWaitCalls = [];
  final List<String> selectPaneIds = [];
  final List<(String, SplitDirection, int?, String?)> splitCalls = [];
  final List<String> killPaneIds = [];
  final List<(String, String)> pasteCalls = [];
  final List<(String, int?, int?)> resizePaneCalls = [];
  final List<(String, String, bool, bool)> bracketedPasteCalls = [];

  @override
  Future<void> sendKeysNoWait(
    TmuxCommandExecutor executor,
    String target,
    String keys, {
    bool literal = false,
  }) async {
    sendKeysNoWaitCalls.add((target, keys, literal));
  }

  @override
  Future<void> selectPane(
    TmuxCommandExecutor executor,
    String paneId, {
    String? previousPaneId,
  }) async {
    selectPaneIds.add(paneId);
  }

  @override
  Future<void> splitPane(
    TmuxCommandExecutor executor, {
    required String target,
    required SplitDirection direction,
    String? startDirectory,
    int? percentage,
  }) async {
    splitCalls.add((target, direction, percentage, startDirectory));
  }

  @override
  Future<void> killPane(TmuxCommandExecutor executor, String paneId) async {
    killPaneIds.add(paneId);
  }

  @override
  Future<void> pasteText(
    TmuxCommandExecutor executor, {
    required String target,
    required String text,
    bool execute = true,
  }) async {
    pasteCalls.add((target, text));
  }

  @override
  Future<void> resizePane(
    TmuxCommandExecutor executor,
    String paneId, {
    int? cols,
    int? rows,
  }) async {
    resizePaneCalls.add((paneId, cols, rows));
  }

  @override
  Future<void> sendBracketedPaste(
    TmuxCommandExecutor executor, {
    required String paneId,
    required String path,
    bool autoEnter = false,
    bool bracketedPaste = true,
  }) async {
    bracketedPasteCalls.add((paneId, path, autoEnter, bracketedPaste));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeExecutor implements TmuxCommandExecutor {
  @override
  bool get isConnected => true;

  @override
  String? get tmuxPath => 'tmux';

  @override
  Future<CommandResult> execute(CommandRequest request) async =>
      const CommandResult(
        outputSeparation: CommandOutputSeparation.separated,
        actualTransport: CommandTransport.ephemeral,
      );

  @override
  Future<void> sendKeysCommand(String command) async {}

  @override
  Future<void> setWindowRestoreTrap(List<String> windowTargets) async {}

  @override
  Future<void> restoreWindowsNoWait(List<String> targets) async {}

  @override
  void write(String data) {}
}
