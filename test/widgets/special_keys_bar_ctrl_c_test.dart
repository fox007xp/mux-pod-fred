// ^C 标准键：点击即发 C-c，不与修饰子合成。
import 'package:flutter_test/flutter_test.dart';
import 'helpers/special_keys_bar_harness.dart';

void main() {
  group('SpecialKeysBar ^C', () {
    testWidgets('default row sends C-c', (tester) async {
      final specials = <String>[];
      await tester.pumpWidget(customHarness(onSpecialKeyPressed: specials.add));
      await tester.pump();

      await tester.tap(find.text('^C'));
      await tester.pump();

      expect(specials, ['C-c']);
    });

    testWidgets('with CTRL latched it still sends plain C-c', (tester) async {
      final specials = <String>[];
      await tester.pumpWidget(customHarness(onSpecialKeyPressed: specials.add));
      await tester.pump();

      await tester.tap(find.text('CTRL'));
      await tester.pump();
      await tester.tap(find.text('^C'));
      await tester.pump();

      expect(specials, ['C-c']);
    });

    testWidgets('generic row renders ^C and sends C-c', (tester) async {
      final specials = <String>[];
      await tester.pumpWidget(
        customHarness(
          row1Tokens: ['esc', 'ctrl_c'],
          onSpecialKeyPressed: specials.add,
        ),
      );
      await tester.pump();

      await tester.tap(find.text('^C'));
      await tester.pump();

      expect(specials, ['C-c']);
    });
  });
}
