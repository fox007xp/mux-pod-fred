import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  group('About category', () {
    testWidgets('displays Source Code link', (tester) async {
      await buildSettingsApp(tester);
      await openCategory(tester, 'About');

      await scrollUntilFound(tester, find.text('Source Code'));
      expect(find.text('Source Code'), findsOneWidget);
      expect(find.text('github.com/fox007xp/mux-pod-fred'), findsOneWidget);
      expect(find.text('github.com/moezakura/mux-pod'), findsNothing);
    });

    testWidgets('opens the fork repository from the Source Code tile', (
      tester,
    ) async {
      // 拦截 url_launcher 的平台通道，记录实际请求打开的地址
      // （与 test/utils/external_links_test.dart 同一手法）
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await buildSettingsApp(tester);
      await openCategory(tester, 'About');
      await scrollUntilFound(tester, find.text('Source Code'));

      await tester.tap(find.text('Source Code'));
      await tester.pumpAndSettle();

      final launches = calls.where((c) => c.method == 'launch').toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://github.com/fox007xp/mux-pod-fred',
      );
    });
  });
}
