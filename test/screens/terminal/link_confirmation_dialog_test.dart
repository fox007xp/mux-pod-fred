import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/link_confirmation_dialog.dart';

/// confirmExternalLink（OSC 8 链接确认模态框、Issue #61 / 🤝#3）的
/// widget 测试。
///
/// OS 侧限制（AndroidManifest queries、浏览器有无）不在验证范围内
/// （由真机确认补充）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const targetUrl = 'https://example.com/very/long/path?q=1#frag';

  /// pump 模态框的 harness。[result] 在回调完成后被改写。
  Future<({Future<void> Function() trigger, bool Function() result})>
  pumpHarness(WidgetTester tester) async {
    var result = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await confirmExternalLink(context, Uri.parse(targetUrl));
            },
            child: const Text('trigger'),
          ),
        ),
      ),
    );
    return (
      trigger: () => tester.tap(find.text('trigger')),
      result: () => result,
    );
  }

  testWidgets('用 SelectableText 显示 URL 全文', (tester) async {
    final harness = await pumpHarness(tester);
    await harness.trigger();
    await tester.pumpAndSettle();

    expect(find.text('Open Link?'), findsOneWidget);
    // 显示 URL 全文（打开前确认、可复制、缓解钓鱼风险）
    expect(find.text(targetUrl), findsOneWidget);
  });

  testWidgets('点击“打开”返回 true', (tester) async {
    final harness = await pumpHarness(tester);
    await harness.trigger();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(harness.result(), isTrue);
  });

  testWidgets('点击“取消”返回 false', (tester) async {
    final harness = await pumpHarness(tester);
    await harness.trigger();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(harness.result(), isFalse);
  });

  testWidgets('点击扫描范围外 dismiss 也按 false 处理', (tester) async {
    final harness = await pumpHarness(tester);
    await harness.trigger();
    await tester.pumpAndSettle();

    // 点击对话框外（屏幕左上角）→ barrier dismiss
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(harness.result(), isFalse);
  });
}
