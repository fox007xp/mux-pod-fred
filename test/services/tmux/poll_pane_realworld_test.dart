import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/command/command_result.dart';
import 'package:flutter_muxpod/services/tmux/tmux_command_executor.dart';
import 'package:flutter_muxpod/services/tmux/ops/content_operations.dart';
import 'package:flutter_muxpod/services/tmux/tmux_facade.dart';

/// pollPane 输出解析的回归测试（Issue #70 数据层根本修复）。
///
/// 旧的「按最后一个换行反向切割」解析方式在 capture-pane 最后一行为空行时，
/// 会把那个换行误当作「与光标行的分隔」消耗掉，导致最后的空行被丢弃
/// （这正是光标位置往上偏一行、以及偏移 1 行错位的根因）。改用标记分隔后空行得以保留。
class _FakeExecutor implements TmuxCommandExecutor {
  _FakeExecutor(this.output);

  final String output;

  @override
  Future<CommandResult> execute(CommandRequest request) async => CommandResult(
    mergedOutput: output,
    outputSeparation: CommandOutputSeparation.merged,
    actualTransport: CommandTransport.persistent,
  );

  @override
  bool get isConnected => true;

  @override
  String? get tmuxPath => '/usr/bin/tmux';

  @override
  Future<void> sendKeysCommand(String command) async {}

  @override
  Future<void> setWindowRestoreTrap(List<String> windowTargets) async {}

  @override
  Future<void> restoreWindowsNoWait(List<String> targets) async {}

  @override
  void write(String data) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 模拟经过 PersistentShell 处理（首尾各去掉一个换行）后的字节序列，
  /// 构造带标记分隔的 pollPane 输出数据。
  String framed(String capture, String cursorLine, String modeLine) {
    final sep = tmuxPollSeparator('deadbeef12345678');
    return '$sep\n$capture$sep$cursorLine\n$sep$modeLine\n$sep';
  }

  group('pollPane (marker-separated output)', () {
    test('preserves trailing empty line of capture (Issue #70)', () async {
      // Claude Code 等 TUI 界面特征：界面行 + 底部空行（最后一行为空）加历史输出
      final rows = [
        ...List.generate(41, (i) => 'hist-$i'),
        ...List.generate(20, (i) => 'ui-row-$i'),
        ...List.generate(19, (i) => ''),
      ];
      final capture = '${rows.join('\n')}\n';
      final snap = await TmuxFacade().pollPane(
        _FakeExecutor(framed(capture, '2,17,44,39', '')),
        target: '%0',
      );

      expect(snap.cursorX, 2);
      expect(snap.cursorY, 17);
      expect(snap.paneWidth, 44);
      expect(snap.paneHeight, 39);
      expect(snap.paneMode, '');
      // 41（历史）+ 39（窗格行）= 80 行，末尾空行不能丢失。
      final lines = snap.content.rawText.split('\n');
      expect(lines.length, 80);
      // 应用光标所在行换算：80 - 39 + 17 = 58（0 基索引）对应 ui-row-17
      expect(lines[80 - 39 + 17], 'ui-row-17');
    });

    test('preserves capture first line when empty', () async {
      final capture = '\nB\n\n';
      final snap = await TmuxFacade().pollPane(
        _FakeExecutor(framed(capture, '0,1,10,3', '')),
        target: '%0',
      );
      expect(snap.content.rawText.split('\n'), ['', 'B', '']);
    });

    test('parses copy-mode pane mode', () async {
      final capture = 'a\nb\n';
      final snap = await TmuxFacade().pollPane(
        _FakeExecutor(framed(capture, '3,0,10,2', 'copy-mode')),
        target: '%0',
      );
      expect(snap.paneMode, 'copy-mode');
      expect(snap.content.rawText.split('\n'), ['a', 'b']);
    });

    test('cursor line with trailing content is split exactly', () async {
      final capture = 'x\n';
      final snap = await TmuxFacade().pollPane(
        _FakeExecutor(framed(capture, '10,0,80,1', '')),
        target: '%0',
      );
      expect(snap.cursorX, 10);
      expect(snap.content.rawText, 'x');
    });
  });

  group('pollPane (legacy unframed output fallback)', () {
    test('parses legacy fixtures without markers', () async {
      final snap = await TmuxFacade().pollPane(
        _FakeExecutor('hello\n7,8,90,30\n'),
        target: '%0',
      );
      expect(snap.content.rawText, 'hello');
      expect(snap.cursorX, 7);
      expect(snap.cursorY, 8);
      expect(snap.paneHeight, 30);
    });
  });
}
