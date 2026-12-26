import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers/special_keys_bar_harness.dart';

void main() {
  group('SpecialKeysBar direct input field', () {
    testWidgets('direct input toggle shows a text label', (tester) async {
      await tester.pumpWidget(customHarness(directInput: false));
      await tester.pump();

      // 默认英文环境下，闪电按钮带 "Direct" 文字，不再只有图标。
      expect(find.text('Direct'), findsOneWidget);
    });

    testWidgets('typed text stays visible and is sent exactly once', (
      tester,
    ) async {
      final keys = <String>[];
      await tester.pumpWidget(
        customHarness(directInput: true, onKeyPressed: keys.add),
      );
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();

      // The field keeps the typed text visible (not cleared to the sentinel).
      expect(visibleText(tester), 'models');
      expect(keys, ['models']);
    });

    testWidgets('deleting text sends BSpace for each removed char', (
      tester,
    ) async {
      final keys = <String>[];
      final specials = <String>[];
      await tester.pumpWidget(
        customHarness(
          directInput: true,
          onKeyPressed: keys.add,
          onSpecialKeyPressed: specials.add,
        ),
      );
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      expect(keys, ['models']);

      await tester.enterText(directInputField(), 'mode');
      await tester.pump();

      expect(specials.where((k) => k == 'BSpace').length, 2);
      expect(visibleText(tester), 'mode');
    });

    testWidgets('submit sends Enter and clears the field', (tester) async {
      final specials = <String>[];
      await tester.pumpWidget(
        customHarness(directInput: true, onSpecialKeyPressed: specials.add),
      );
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      expect(visibleText(tester), 'models');

      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();

      expect(specials, contains('Enter'));
      expect(visibleText(tester), isEmpty);
    });

    testWidgets('keepKeyboardOnEnter keeps focus after submit', (tester) async {
      final specials = <String>[];
      await tester.pumpWidget(
        customHarness(
          directInput: true,
          keepKeyboardOnEnter: true,
          onSpecialKeyPressed: specials.add,
        ),
      );
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();

      await tester.testTextInput.receiveAction(TextInputAction.send);
      // 通过同步 requestFocus() 取消 unfocus（框架内建机制）
      // 是框架明确支持的机制：editable_text._restartConnectionIfNeeded）。
      // 用 1 次 pump 消耗完微任务，再用 settle 完成 post-frame 的
      // 让 sentinel 重新重置也执行完成。
      await tester.pump();
      await tester.pumpAndSettle();

      expect(specials, contains('Enter'));
      expect(visibleText(tester), isEmpty);
      // 发送后输入框不丢失焦点（软键盘保持弹出）
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isTrue,
      );
    });

    testWidgets('default (off) unfocuses after submit (regression guard)', (
      tester,
    ) async {
      await tester.pumpWidget(customHarness(directInput: true));
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();

      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();

      // 设置关闭（默认）：与原来一样发送后移除焦点
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isFalse,
      );
    });

    testWidgets('field disables autocorrect and smart punctuation', (
      tester,
    ) async {
      await tester.pumpWidget(
        customHarness(directInput: true, onKeyPressed: (_) {}),
      );
      await tester.pump();

      // 由于是直接透传的输入框，需要禁止系统改写文本（如 ".."→"‥"）
      // 禁止自动纠错（Issue：iOS 自动纠错破坏命令输入）。
      final field = tester.widget<TextField>(directInputField());
      expect(field.autocorrect, isFalse);
      expect(field.smartDashesType, SmartDashesType.disabled);
      expect(field.smartQuotesType, SmartQuotesType.disabled);
      // 不禁用 enableSuggestions：Android 引擎会向 inputType 附加
      // 附加 TYPE_TEXT_VARIATION_VISIBLE_PASSWORD 会导致 IME 转换（文字输入）
      // 无法实现（因此不与 autocorrect=false 同时使用）。
      expect(field.enableSuggestions, isTrue);
    });
  });
  group('SpecialKeysBar CJK mode (v0.7.0-pre4 behavior)', () {
    testWidgets('committed text is sent in full and the field clears', (
      tester,
    ) async {
      final keys = <String>[];
      await tester.pumpWidget(
        customHarness(directInput: true, cjkMode: true, onKeyPressed: keys.add),
      );
      await tester.pump();

      await tester.enterText(directInputField(), '你好世界呀');
      await tester.pump();

      // pre4 行为：确认文本全文发送，输入框重置回 sentinel
      expect(keys, ['你好世界呀']);
      expect(visibleText(tester), isEmpty);

      // 后续追加输入每次也都全文发送（输入框不留残留文本）
      await tester.enterText(directInputField(), 'abc');
      await tester.pump();
      expect(keys, ['你好世界呀', 'abc']);
      expect(visibleText(tester), isEmpty);
    });

    testWidgets('iOS duplicate insertion is trimmed to composing text', (
      tester,
    ) async {
      final keys = <String>[];
      await tester.pumpWidget(
        customHarness(directInput: true, cjkMode: true, onKeyPressed: keys.add),
      );
      await tester.pump();

      // IME 转换中（带组合区间）的更新：不发送
      final field = tester.widget<TextField>(directInputField());
      final controller = field.controller!;
      controller.value = const TextEditingValue(
        text: '\u200B你好世界呀',
        composing: TextRange(start: 1, end: 6),
      );
      await tester.pump();
      expect(keys, isEmpty);

      // iOS 自动确认 bug：composing 文本被作为重复插入提交
      controller.value = const TextEditingValue(
        text: '\u200B你好世界呀你好世界呀',
        selection: TextSelection.collapsed(offset: 11),
      );
      await tester.pump();

      // 重复部分被剔除，只把 composing 文本发送一次
      expect(keys, ['你好世界呀']);
    });

    testWidgets('toggling CJK mode resets the field to sentinel', (
      tester,
    ) async {
      final keys = <String>[];
      await tester.pumpWidget(
        customHarness(directInput: true, onKeyPressed: keys.add),
      );
      await tester.pump();

      // 普通模式（增量发送）下保留输入文本
      await tester.enterText(directInputField(), 'ls');
      await tester.pump();
      expect(visibleText(tester), 'ls');

      // 切换到 CJK 模式：残留文本会被清空
      await tester.pumpWidget(
        customHarness(directInput: true, cjkMode: true, onKeyPressed: keys.add),
      );
      await tester.pump();
      expect(visibleText(tester), isEmpty);
    });

    testWidgets('CJK mode + keepKeyboardOnEnter keeps focus after submit', (
      tester,
    ) async {
      final keys = <String>[];
      final specials = <String>[];
      await tester.pumpWidget(
        customHarness(
          directInput: true,
          cjkMode: true,
          keepKeyboardOnEnter: true,
          onKeyPressed: keys.add,
          onSpecialKeyPressed: specials.add,
        ),
      );
      await tester.pump();

      await tester.enterText(directInputField(), 'models');
      await tester.pump();
      // CJK 模式：输入确认已发送全文，输入框已清空
      expect(keys, ['models']);
      expect(visibleText(tester), isEmpty);

      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pumpAndSettle();

      // 'Enter' 仅发送一次，输入框清空并保持焦点
      expect(specials.where((k) => k == 'Enter').length, 1);
      expect(visibleText(tester), isEmpty);
      expect(
        tester.widget<TextField>(directInputField()).focusNode!.hasFocus,
        isTrue,
      );
    });
  });
}
