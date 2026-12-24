import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_menu.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_terminal_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 终端菜单的"手势说明"条目（审计项 14）。
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  /// 打开终端菜单的测试宿主，返回各动作的触发次数。
  Future<({int Function() disconnects, int Function() sheetCloses})> pumpMenu(
    WidgetTester tester,
  ) async {
    var disconnects = 0;
    var sheetCloses = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => TerminalMenu.show(
                context: context,
                mode: TerminalMode.normal,
                isZoomed: false,
                effectiveZoom: 1.0,
                onExitToNormalMode: () {},
                onEnterScrollSendMode: () {},
                onEnterSelectMode: () {},
                onResetZoom: () {},
                onOpenSettings: () {},
                onDisconnect: () => disconnects++,
                onSheetClosed: () => sheetCloses++,
              ),
              child: const Text('open menu'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open menu'));
    await tester.pumpAndSettle();
    return (disconnects: () => disconnects, sheetCloses: () => sheetCloses);
  }

  testWidgets('菜单里有"手势说明"，排在"断开"之前', (tester) async {
    await pumpMenu(tester);

    expect(find.text(l10n.termGestureGuide), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(l10n.termGestureGuide)).dy,
      lessThan(tester.getTopLeft(find.text(l10n.termDisconnect)).dy),
    );
  });

  testWidgets('点"手势说明"打开说明对话框，不触发断开', (tester) async {
    final counts = await pumpMenu(tester);

    await tester.tap(find.text(l10n.termGestureGuide));
    await tester.pumpAndSettle();

    expect(find.text(l10n.termGestureGuide), findsOneWidget);
    expect(find.text(l10n.termGestureGuideBody), findsOneWidget);
    expect(counts.disconnects(), 0);
    expect(counts.sheetCloses(), 1);
  });

  testWidgets('关闭说明对话框后回到终端', (tester) async {
    await pumpMenu(tester);
    await tester.tap(find.text(l10n.termGestureGuide));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.termClose));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l10n.termGestureGuide), findsNothing);
  });

  testWidgets('横屏低高度下菜单可滚动，滑到底部能点击"断开连接"且不溢出', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final counts = await pumpMenu(tester);

    expect(
      tester.takeException(),
      isNull,
      reason: '横屏下不应出现 RenderFlex overflow',
    );

    await tester.ensureVisible(find.text(l10n.termDisconnect));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.termDisconnect));
    await tester.pumpAndSettle();

    expect(counts.disconnects(), 1);
    expect(counts.sheetCloses(), 1);
    expect(tester.takeException(), isNull);
  });
}
