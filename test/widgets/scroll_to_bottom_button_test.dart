import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/widgets/scroll_to_bottom_button.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

BoxDecoration _decoration(WidgetTester tester) {
  final container = tester.widget<AnimatedContainer>(
    find.byType(AnimatedContainer),
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  group('ScrollToBottomButton (FAB 锁定功能)', () {
    testWidgets('locked=true 时即使未调用 show() 也显示，pump 3 秒也不消失', (tester) async {
      await tester.pumpWidget(
        _wrap(ScrollToBottomButton(locked: true, onPressed: () {})),
      );
      // 锁定期间即使不调用 show() 也显示（不是 SizedBox.shrink）。
      expect(find.byType(AnimatedContainer), findsOneWidget);
      expect(
        _decoration(tester).color,
        isNot(Colors.transparent),
        reason: '锁定期间应始终以激活背景显示',
      );

      await tester.pump(const Duration(seconds: 3));
      expect(
        find.byType(AnimatedContainer),
        findsOneWidget,
        reason: '经过 3 秒后显示仍应保持',
      );
      expect(
        _decoration(tester).color,
        isNot(Colors.transparent),
        reason: '经过 3 秒后激活背景仍应保持',
      );
    });

    testWidgets(
      'locked=true 时图标为 vertical_align_bottom，通常时为 keyboard_double_arrow_down',
      (tester) async {
        await tester.pumpWidget(
          _wrap(ScrollToBottomButton(locked: true, onPressed: () {})),
        );
        expect(find.byIcon(Icons.vertical_align_bottom), findsOneWidget);

        // 通常时: show() 前不显示 → show() 后为 keyboard_double_arrow_down。
        final key = GlobalKey<ScrollToBottomButtonState>();
        await tester.pumpWidget(
          _wrap(ScrollToBottomButton(key: key, onPressed: () {})),
        );
        expect(
          find.byType(AnimatedContainer),
          findsNothing,
          reason: 'locked=false 且未调用 show() 时不应显示',
        );
        key.currentState!.show();
        await tester.pump();
        expect(find.byIcon(Icons.keyboard_double_arrow_down), findsOneWidget);
      },
    );

    testWidgets('点击触发 onPressed，长按触发 onLongPress', (tester) async {
      var tapped = 0;
      var longPressed = 0;
      final key = GlobalKey<ScrollToBottomButtonState>();
      await tester.pumpWidget(
        _wrap(
          ScrollToBottomButton(
            key: key,
            onPressed: () => tapped++,
            onLongPress: () => longPressed++,
          ),
        ),
      );
      key.currentState!.show();
      await tester.pump();

      await tester.tap(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(tapped, 1, reason: '点击应触发 onPressed');
      expect(longPressed, 0);

      await tester.longPress(find.byType(ScrollToBottomButton));
      await tester.pump();
      expect(longPressed, 1, reason: '长按应触发 onLongPress');
      expect(tapped, 1, reason: '长按不应触发 onPressed');
    });

    testWidgets('locked 从 true→false 后，若正在显示则 3 秒后淡出', (tester) async {
      final key = GlobalKey<ScrollToBottomButtonState>();
      await tester.pumpWidget(
        _wrap(ScrollToBottomButton(key: key, locked: true, onPressed: () {})),
      );
      // 先用 show() 把 _visible 立起来（作为解锁后残留对策的前提）。
      key.currentState!.show();
      await tester.pump();
      expect(_decoration(tester).color, isNot(Colors.transparent));

      // 解除锁定（true → false）。
      await tester.pumpWidget(
        _wrap(ScrollToBottomButton(key: key, locked: false, onPressed: () {})),
      );
      await tester.pump();
      expect(
        _decoration(tester).color,
        isNot(Colors.transparent),
        reason: '刚解除锁定时仍应显示且处于激活状态',
      );
      expect(find.byIcon(Icons.keyboard_double_arrow_down), findsOneWidget);

      // 消化 3 秒淡出定时器 + 动画后应转为非激活背景。
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        _decoration(tester).color,
        Colors.transparent,
        reason: '解除锁定 3 秒后激活背景应消失',
      );
    });
  });
}
