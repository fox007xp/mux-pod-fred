import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_input_ports.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_key_sender.dart';
import 'package:flutter_muxpod/services/backend/domain/pane_writer.dart';
import 'package:flutter_muxpod/services/ssh/input_queue.dart' show InputQueue;

/// 只实现 pasteText 的 fake writer，需要时抛出 [error]。
class _FakePaneWriter implements PaneWriter {
  _FakePaneWriter({this.error});

  final Object? error;
  final List<String> pasted = [];

  @override
  Future<void> pasteText(String paneId, String text) async {
    final pasteError = error;
    if (pasteError != null) throw pasteError;
    pasted.add(text);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSend implements TerminalPaneSendPort {
  _FakeSend({this.writer, this.paneId = '%0', this.connected = true});

  final PaneWriter? writer;
  final String? paneId;
  final bool connected;

  @override
  PaneWriter? get paneWriter => writer;
  @override
  String? get currentPaneId => paneId;
  @override
  bool get isConnected => connected;
  @override
  String? get currentTmuxTarget => null;
  @override
  void boostPolling() {}
  @override
  void recordHerdrSwitchEvent(String event) {}
  @override
  Future<void> enterCopyMode(String target) async {}
  @override
  Future<void> exitCopyMode(String target) async {}
}

class _FakeCaps implements TerminalInputCapabilities {
  const _FakeCaps({this.paste = true});

  final bool paste;

  @override
  bool get canPaste => paste;
  @override
  bool get canSendText => true;
  @override
  bool get canSendSpecialKey => true;
  @override
  bool get canFocusDirection => true;
  @override
  bool get canCopyMode => true;
  @override
  bool get canWheelSend => true;
}

class _FakeHost implements TerminalInputHost {
  int multilineNeedsConnection = 0;
  int inputSendFailed = 0;

  @override
  bool get isMounted => true;
  @override
  bool get isDisposed => false;
  @override
  void markNeedsBuild() {}
  @override
  void showScrollToBottomButton() {}
  @override
  void notifyInputQueueFull() {}
  @override
  void notifyMultilineNeedsConnection() => multilineNeedsConnection++;
  @override
  void notifyHerdrInvalidKey() {}
  @override
  void notifyInputSendFailed() => inputSendFailed++;
}

/// 在 Consumer 里取 WidgetRef，生成被测 sender。
Future<TerminalKeySender> _pumpSender(
  WidgetTester tester, {
  required _FakeSend send,
  _FakeCaps caps = const _FakeCaps(),
  _FakeHost? host,
}) async {
  final effectiveHost = host ?? _FakeHost();
  late TerminalKeySender sender;
  await tester.pumpWidget(
    ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          sender = TerminalKeySender(
            ref: ref,
            send: send,
            caps: caps,
            host: effectiveHost,
            copyModeDetected: () => false,
          );
          return const SizedBox();
        },
      ),
    ),
  );
  return sender;
}

/// [TerminalKeySender.sendMultilineText] 各分支返回的结果（TERM-INPUT-008）。
void main() {
  group('TerminalKeySender.sendMultilineText', () {
    testWidgets('connected: pastes the text and reports sent', (tester) async {
      final writer = _FakePaneWriter();
      final sender = await _pumpSender(tester, send: _FakeSend(writer: writer));

      final result = await sender.sendMultilineText('echo hi');

      expect(result, MultilineSendResult.sent);
      expect(writer.pasted, ['echo hi']);
      expect(sender.queuedLength, 0);
    });

    testWidgets('paste exception: reports failed without notifying', (
      tester,
    ) async {
      final host = _FakeHost();
      final sender = await _pumpSender(
        tester,
        send: _FakeSend(writer: _FakePaneWriter(error: Exception('boom'))),
        host: host,
      );

      final result = await sender.sendMultilineText('echo hi');

      expect(result, MultilineSendResult.failed);
      // 提示由调用方在输入面板关闭后显示，sender 自己不弹。
      expect(host.inputSendFailed, 0);
      expect(host.multilineNeedsConnection, 0);
      expect(sender.queuedLength, 0);
    });

    testWidgets(
      'disconnected multi-line: reports needsConnection without notifying '
      'or queuing',
      (tester) async {
        final host = _FakeHost();
        final writer = _FakePaneWriter();
        final sender = await _pumpSender(
          tester,
          send: _FakeSend(writer: writer, connected: false),
          host: host,
        );

        final result = await sender.sendMultilineText('echo one\necho two');

        expect(result, MultilineSendResult.needsConnection);
        expect(host.multilineNeedsConnection, 0);
        expect(host.inputSendFailed, 0);
        expect(sender.queuedLength, 0);
        expect(writer.pasted, isEmpty);
      },
    );

    testWidgets('disconnected single-line: queues and reports sent', (
      tester,
    ) async {
      final writer = _FakePaneWriter();
      final sender = await _pumpSender(
        tester,
        send: _FakeSend(writer: writer, connected: false),
      );

      final result = await sender.sendMultilineText('echo hi');

      expect(result, MultilineSendResult.sent);
      expect(sender.queuedLength, 'echo hi'.length);
      expect(writer.pasted, isEmpty);
    });

    // 队列上限 1000 字符，满了以后 enqueue 什么都不做。这时不能再报 sent：
    // 调用方会据此关闭输入面板并清掉草稿。
    testWidgets('disconnected with a full queue: reports failed', (
      tester,
    ) async {
      final writer = _FakePaneWriter();
      final sender = await _pumpSender(
        tester,
        send: _FakeSend(writer: writer, connected: false),
      );
      final filler = 'a' * InputQueue.maxSize;
      expect(await sender.sendMultilineText(filler), MultilineSendResult.sent);
      expect(sender.queuedLength, InputQueue.maxSize);

      final result = await sender.sendMultilineText('echo hi');

      expect(result, MultilineSendResult.failed);
      // 队列原样保留，这条命令没有进去，也没有发出去
      expect(sender.queuedLength, InputQueue.maxSize);
      expect(writer.pasted, isEmpty);
    });

    testWidgets('empty text: reports sent without sending anything', (
      tester,
    ) async {
      final writer = _FakePaneWriter();
      final sender = await _pumpSender(tester, send: _FakeSend(writer: writer));

      final result = await sender.sendMultilineText('');

      expect(result, MultilineSendResult.sent);
      expect(writer.pasted, isEmpty);
      expect(sender.queuedLength, 0);
    });

    testWidgets('paste not allowed, no writer or no pane: reports failed', (
      tester,
    ) async {
      final writer = _FakePaneWriter();

      final pasteDisabled = await _pumpSender(
        tester,
        send: _FakeSend(writer: writer),
        caps: const _FakeCaps(paste: false),
      );
      expect(
        await pasteDisabled.sendMultilineText('echo hi'),
        MultilineSendResult.failed,
      );

      final noWriter = await _pumpSender(tester, send: _FakeSend());
      expect(
        await noWriter.sendMultilineText('echo hi'),
        MultilineSendResult.failed,
      );

      final noPane = await _pumpSender(
        tester,
        send: _FakeSend(writer: writer, paneId: null),
      );
      expect(
        await noPane.sendMultilineText('echo hi'),
        MultilineSendResult.failed,
      );

      expect(writer.pasted, isEmpty);
      expect(noWriter.queuedLength, 0);
      expect(noPane.queuedLength, 0);
    });
  });
}
