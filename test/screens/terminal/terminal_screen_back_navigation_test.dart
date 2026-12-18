// 系统返回键：非普通模式下先退回普通模式，不离开终端。
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

void main() {
  group('系统返回键', () {
    testWidgets('选择模式下返回键先退回普通模式，不离开终端', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Select / Copy Text');
      expect(mode(tester), TerminalMode.select);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(mode(tester), TerminalMode.normal);
      expect(find.byType(TerminalScreen), findsOneWidget);
    });

    testWidgets('滚动发送模式下返回键先退回普通模式，不离开终端', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );
      await enterMode(tester, 'Scroll Send Mode');
      expect(mode(tester), TerminalMode.scrollSend);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(mode(tester), TerminalMode.normal);
      expect(find.byType(TerminalScreen), findsOneWidget);
    });
  });
}
