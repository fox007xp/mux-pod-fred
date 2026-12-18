// 进入终端后，该服务器的会话列表同步到首页"最近会话"。
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

void main() {
  testWidgets('进入终端后最近会话包含该服务器的全部会话', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: kKeySendSettings,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TerminalScreen)),
    );
    final sessions = container.read(activeSessionsProvider).sessions;

    expect(
      sessions.map((s) => s.sessionName),
      containsAll(['mysession', 'other']),
    );
    expect(sessions.every((s) => s.connectionId == 'test-conn'), isTrue);
  });
}
