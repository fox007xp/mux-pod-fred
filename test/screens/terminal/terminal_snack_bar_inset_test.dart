import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_snack_bar_inset.dart';

void main() {
  Widget buildHarness({
    required ValueNotifier<double> bottomBarHeight,
    ThemeData? theme,
  }) {
    final effectiveTheme =
        theme ??
        ThemeData(
          snackBarTheme: const SnackBarThemeData(
            behavior: SnackBarBehavior.floating,
          ),
        );
    return MaterialApp(
      theme: effectiveTheme,
      home: TerminalSnackBarInsetScope(
        bottomBar: ValueListenableBuilder<double>(
          valueListenable: bottomBarHeight,
          builder: (context, h, _) =>
              SizedBox(key: const ValueKey('bottomBar'), height: h),
        ),
        builder: (bottomBar) => Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('long press hint'),
                            duration: Duration(seconds: 30),
                          ),
                        );
                      },
                      child: const Text('show snack'),
                    ),
                  ),
                ),
                bottomBar,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder snackBarCapsule() => find.descendant(
    of: find.byType(SnackBar),
    matching: find.byType(Material),
  );

  testWidgets(
    'floating SnackBar floats above the bottom key bar instead of covering it',
    (tester) async {
      final height = ValueNotifier<double>(140);
      addTearDown(height.dispose);
      await tester.pumpWidget(buildHarness(bottomBarHeight: height));
      await tester.pumpAndSettle();

      await tester.tap(find.text('show snack'));
      await tester.pumpAndSettle();
      expect(find.text('long press hint'), findsOneWidget);

      final capsuleRect = tester.getRect(snackBarCapsule().first);
      final barRect = tester.getRect(find.byKey(const ValueKey('bottomBar')));

      expect(
        capsuleRect.bottom,
        lessThanOrEqualTo(barRect.top),
        reason: 'SnackBar 胶囊不能盖住底部键栏/LIVE 输入框区域',
      );
      expect(
        barRect.top - capsuleRect.bottom,
        inInclusiveRange(4, 32),
        reason: '避让间距应贴近键栏上方（含 8dp 间隙量级），而不是悬空过高',
      );
    },
  );

  testWidgets('bottom inset follows dynamic bottom bar height changes', (
    tester,
  ) async {
    final height = ValueNotifier<double>(140);
    addTearDown(height.dispose);
    await tester.pumpWidget(buildHarness(bottomBarHeight: height));
    await tester.pumpAndSettle();

    height.value = 48;
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('show snack'));
    await tester.pumpAndSettle();

    final capsuleRect = tester.getRect(snackBarCapsule().first);
    final barRect = tester.getRect(find.byKey(const ValueKey('bottomBar')));
    expect(capsuleRect.bottom, lessThanOrEqualTo(barRect.top));
    expect(barRect.top - capsuleRect.bottom, inInclusiveRange(4, 32));
  });

  testWidgets(
    'overrides only insetPadding and keeps other snackBarTheme fields',
    (tester) async {
      final height = ValueNotifier<double>(100);
      addTearDown(height.dispose);
      const customTheme = SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.teal,
        elevation: 7,
      );
      await tester.pumpWidget(
        buildHarness(
          bottomBarHeight: height,
          theme: ThemeData(snackBarTheme: customTheme),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('show snack'));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(SnackBar));
      final resolved = SnackBarTheme.of(context);
      expect(resolved.behavior, SnackBarBehavior.floating);
      expect(resolved.backgroundColor, Colors.teal);
      expect(resolved.elevation, 7);
      expect(resolved.insetPadding, isNotNull);
      expect(resolved.insetPadding!.bottom, greaterThan(100));
      final barRect = tester.getRect(find.byKey(const ValueKey('bottomBar')));
      expect(
        tester.getRect(snackBarCapsule().first).bottom,
        lessThanOrEqualTo(barRect.top),
      );
    },
  );

  testWidgets(
    'with bottom SafeArea inset, capsule still sits right above key buttons',
    (tester) async {
      final height = ValueNotifier<double>(
        196,
      ); // 140 键内容 + 56 底部 SafeArea 像素（28dp × 2）
      addTearDown(height.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(400, 800),
            padding: EdgeInsets.only(bottom: 28),
            viewPadding: EdgeInsets.only(bottom: 28),
          ),
          child: buildHarness(bottomBarHeight: height),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('show snack'));
      await tester.pumpAndSettle();

      final capsuleRect = tester.getRect(snackBarCapsule().first);
      final barRect = tester.getRect(find.byKey(const ValueKey('bottomBar')));
      // bottomBar 内含 56 底部垫区：扣除后胶囊底应落在键按钮区（barRect.top + 56）上方约 8dp
      expect(capsuleRect.bottom, lessThanOrEqualTo(barRect.top));
      expect(barRect.top - capsuleRect.bottom, inInclusiveRange(4, 40));
    },
  );
}
