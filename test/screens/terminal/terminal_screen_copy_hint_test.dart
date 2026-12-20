// 复制文字的可发现性：菜单入口写明"复制"，首次长按滑动提示一次。
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import '../../helpers/terminal_test_scaffold.dart';
import 'helpers/scroll_send_test_helpers.dart';

const _selectCopyLabel = 'Select / Copy Text';
const _hint =
    'Long-press and swipe sends arrow keys. '
    'To copy text, long-press and hold still, then drag';

/// 普通模式下长按终端并上滑（触发方向键）。
Future<void> longPressSwipeUp(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(AnsiTextView)),
  );
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 150));
  await gesture.moveBy(const Offset(0, -60));
  await tester.pump();
  await gesture.up();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('复制文字入口', () {
    testWidgets('菜单里的选择模式入口写明复制', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );

      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();

      expect(find.text(_selectCopyLabel), findsOneWidget);
    });

    testWidgets('首次长按滑动提示一次，第二次不再提示', (tester) async {
      await TerminalTestScaffold.pumpTerminalScreen(
        tester,
        settings: kKeySendSettings,
      );

      await longPressSwipeUp(tester);
      expect(find.text(_hint), findsOneWidget);

      // 等第一条提示消失，再滑一次。
      await tester.pump(const Duration(seconds: 5));
      await longPressSwipeUp(tester);
      expect(find.text(_hint), findsNothing);
    });
  });
}
