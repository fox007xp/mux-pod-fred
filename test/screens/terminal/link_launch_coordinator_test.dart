import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_view_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 链接启动协调器 `TerminalViewShell.openExternalLink`
/// （Issue #61 / 🤝#3，Phase 4 #12）的 widget 测试。
///
/// 验证「scheme 守卫 → 设置分支（默认 OFF=确认弹窗 / ON=直接启动）→ 外部启动」单一路径。
///
/// 操作系统侧限制（AndroidManifest queries、是否安装浏览器）不在验证范围
/// （通过 MethodChannel mock 与真机验证补充）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/url_launcher');

  /// mock url_launcher 平台通道并记录调用
  /// （与 markdown_preview_link_guard_test.dart 相同手法）。
  List<MethodCall> mockUrlLauncher(WidgetTester tester, bool canLaunch) {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return canLaunch;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    return calls;
  }

  /// 等待 settingsProvider 加载完成的同时，pump 带协调器启动按钮的测试台
  /// （参照 settings_provider_test.dart 模式）。
  Future<ProviderContainer> pumpHarness(
    WidgetTester tester,
    String triggerUrl,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Builder(
            builder: (context) => Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => TerminalViewShell.openExternalLink(
                  context,
                  ref,
                  triggerUrl,
                ),
                child: const Text('trigger'),
              ),
            ),
          ),
        ),
      ),
    );
    // // 先 read 触发 build()，再用 pumpAndSettle 确保异步的 _loadSettings 完成
    //     // （与 settings_provider_test.dart 一致）。
    container.read(settingsProvider);
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('设置 OFF（默认）：经确认弹窗点「打开」→ 外部启动', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final calls = mockUrlLauncher(tester, true);
    await pumpHarness(tester, 'https://example.com/page');

    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    // // 默认（openLinksDirectly = false）显示确认弹窗
    expect(find.text('Open Link?'), findsOneWidget);
    expect(calls.where((c) => c.method == 'canLaunch'), isEmpty);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(calls.where((c) => c.method == 'canLaunch'), hasLength(1));
    final launches = calls.where((c) => c.method == 'launch').toList();
    expect(launches, hasLength(1));
    expect(
      (launches.single.arguments as Map)['url'],
      'https://example.com/page',
    );
  });

  testWidgets('设置 OFF：弹窗点「取消」→ 不进行外部启动', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final calls = mockUrlLauncher(tester, true);
    await pumpHarness(tester, 'https://example.com/page');

    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(calls.where((c) => c.method == 'launch'), isEmpty);
  });

  testWidgets('设置 ON（openLinksDirectly）：无弹窗直接外部启动', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings_open_links_directly': true,
    });
    final calls = mockUrlLauncher(tester, true);
    await pumpHarness(tester, 'https://example.com/page');

    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    // // 不显示弹窗直接启动
    expect(find.text('Open Link?'), findsNothing);
    final launches = calls.where((c) => c.method == 'launch').toList();
    expect(launches, hasLength(1));
    expect(
      (launches.single.arguments as Map)['url'],
      'https://example.com/page',
    );
  });

  testWidgets('非 https/http URL（javascript:）被忽略且无响应', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings_open_links_directly': true,
    });
    final calls = mockUrlLauncher(tester, true);
    await pumpHarness(tester, 'javascript:alert(1)');

    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    // // scheme 守卫生效：不调用 canLaunch 与 launch，也不弹窗
    expect(find.text('Open Link?'), findsNothing);
    expect(calls, isEmpty);
  });
}
