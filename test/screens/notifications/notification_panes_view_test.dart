import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/navigation/current_tab_provider.dart';
import 'package:flutter_muxpod/providers/notification_panes_provider.dart';
import 'package:flutter_muxpod/screens/notifications/panes/notification_panes_view.dart';

/// 记录 `refresh()` 调用次数的替身；[gate] 非空时刷新挂起，直到它完成。
class _FakeAlertPanesNotifier extends AlertPanesNotifier {
  _FakeAlertPanesNotifier({this.gate});

  final Completer<void>? gate;
  int refreshCalls = 0;

  @override
  AlertPanesState build() => const AlertPanesState();

  @override
  Future<void> refresh() {
    refreshCalls++;
    return gate?.future ?? Future<void>.value();
  }
}

void main() {
  /// 启动告警页。页面挂在首页的 IndexedStack 里常驻，首帧后会刷新一次。
  Future<ProviderContainer> pumpScreen(
    WidgetTester tester,
    _FakeAlertPanesNotifier notifier, {
    Locale? locale,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [alertPanesProvider.overrideWith(() => notifier)],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const NotificationPanesScreen(),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(NotificationPanesScreen)),
      listen: false,
    );
  }

  group('NotificationPanesScreen', () {
    testWidgets('切到告警页时刷新一次，切到其他标签不刷新', (tester) async {
      final notifier = _FakeAlertPanesNotifier();
      final container = await pumpScreen(tester, notifier);
      expect(notifier.refreshCalls, 1);

      container.read(currentTabProvider.notifier).setTab(3);
      await tester.pump();
      expect(notifier.refreshCalls, 2);

      container.read(currentTabProvider.notifier).setTab(4);
      await tester.pump();
      expect(notifier.refreshCalls, 2);

      container.read(currentTabProvider.notifier).setTab(3);
      await tester.pump();
      expect(notifier.refreshCalls, 3);
    });

    testWidgets('刷新未完成时切到告警页不重复刷新', (tester) async {
      final gate = Completer<void>();
      final notifier = _FakeAlertPanesNotifier(gate: gate);
      final container = await pumpScreen(tester, notifier);
      expect(notifier.refreshCalls, 1);

      // 首帧的刷新还挂着，这时切到告警页不应再发起一次
      container.read(currentTabProvider.notifier).setTab(3);
      await tester.pump();
      expect(notifier.refreshCalls, 1);

      gate.complete();
      await tester.pumpAndSettle();

      // 刷新完成后，再次切到告警页要能刷新
      container.read(currentTabProvider.notifier).setTab(4);
      await tester.pump();
      container.read(currentTabProvider.notifier).setTab(3);
      await tester.pump();
      expect(notifier.refreshCalls, 2);
    });

    testWidgets('空状态显示告警来源说明', (tester) async {
      await pumpScreen(
        tester,
        _FakeAlertPanesNotifier(),
        locale: const Locale('zh'),
      );

      expect(find.text('没有告警'), findsOneWidget);
      expect(
        find.text('告警来自 tmux 窗口的响铃、活动、静默标记；活动提醒需要在 tmux 里开启 monitor-activity。'),
        findsOneWidget,
      );
    });
  });
}
