import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/custom_keys/custom_key_button.dart';
import 'package:flutter_muxpod/widgets/special_keys_bar.dart';

/// 运行时参数透传（设计书 v2-1）的回归测试。
///
/// 在 didUpdateWidget 中无条件同步 callbacks / cjkMode / keepKeyboardOnEnter
/// 同步到引擎的接线测试。已有 40 个测试只验证了初始值，因此
/// 运行中切换开关（对应 terminal_screen 的 select 监听）在此处统一保证。
void main() {
  Widget harness({
    required bool directInput,
    required bool keepKeyboardOnEnter,
    required bool cjkMode,
    void Function(String)? onKeyPressed,
    void Function(String)? onSpecialKeyPressed,
  }) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 720,
            child: SpecialKeysBar(
              onKeyPressed: onKeyPressed ?? (_) {},
              onSpecialKeyPressed: onSpecialKeyPressed ?? (_) {},
              onInputTap: () {},
              onDirectInputToggle: () {},
              directInputEnabled: directInput,
              cjkMode: cjkMode,
              keepKeyboardOnEnter: keepKeyboardOnEnter,
              hapticFeedback: false,
              rows: [
                const <String>[],
                CustomKeyRows.standardRow1,
                CustomKeyRows.standardRow2,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Finder directInputField() => find.byType(TextField);

  String visibleText(WidgetTester tester) {
    final field = tester.widget<TextField>(directInputField());
    return field.controller!.text.replaceAll('\u200B', '');
  }

  testWidgets(
    'keepKeyboardOnEnter live toggle: false→true keeps focus after submit',
    (tester) async {
      // 默认 false：发送后按框架默认行为取消焦点
      await tester.pumpWidget(
        harness(directInput: true, keepKeyboardOnEnter: false, cjkMode: false),
      );
      await tester.pump();
      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isFalse,
      );

      // 运行中切换为 true（didUpdateWidget 无条件透传）→ 重新 pump
      await tester.pumpWidget(
        harness(directInput: true, keepKeyboardOnEnter: true, cjkMode: false),
      );
      await tester.pump();
      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isTrue,
      );
    },
  );

  testWidgets(
    'keepKeyboardOnEnter live toggle: true→false unfocuses after submit',
    (tester) async {
      await tester.pumpWidget(
        harness(directInput: true, keepKeyboardOnEnter: true, cjkMode: false),
      );
      await tester.pump();
      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isTrue,
      );

      // 运行中切换为 false → 发送后恢复自动取消焦点
      await tester.pumpWidget(
        harness(directInput: true, keepKeyboardOnEnter: false, cjkMode: false),
      );
      await tester.pump();
      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isFalse,
      );
    },
  );

  testWidgets('cjkMode live toggle: delta mode switches to full-send mode', (
    tester,
  ) async {
    final keys = <String>[];
    // 普通模式（增量发送）：文本保留在输入框内
    await tester.pumpWidget(
      harness(
        directInput: true,
        keepKeyboardOnEnter: false,
        cjkMode: false,
        onKeyPressed: keys.add,
      ),
    );
    await tester.pump();
    await tester.enterText(directInputField(), 'ls');
    await tester.pump();
    expect(keys, ['ls']);
    expect(visibleText(tester), 'ls');

    // 运行中切到 CJK 模式（无条件透传）→ 切换为全文发送并清空输入框
    await tester.pumpWidget(
      harness(
        directInput: true,
        keepKeyboardOnEnter: false,
        cjkMode: true,
        onKeyPressed: keys.add,
      ),
    );
    await tester.pump();
    // 切换模式时输入框会重置为 sentinel
    expect(visibleText(tester), isEmpty);

    await tester.enterText(directInputField(), 'abc');
    await tester.pump();
    expect(keys, ['ls', 'abc']);
    expect(visibleText(tester), isEmpty);
  });
}
