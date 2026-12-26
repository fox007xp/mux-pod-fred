import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Helper that wraps the dialog content in a testable widget tree.
Widget _buildWidget({
  String initialValue = '',
  required void Function(String) onValueChanged,
  required Future<void> Function(String) onSend,
}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: buildInputDialogContentForTesting(
        initialValue: initialValue,
        onValueChanged: onValueChanged,
        onSend: onSend,
      ),
    ),
  );
}

/// 沿用既有测试的结构（pumpWidget → pump → 按键合成 → pump）。
/// 修饰键合成顺序为 down → key → up（按下顺序是 HardwareKeyboard 状态的前提）。
void main() {
  group('InputDialogContent – Enter key behaviour', () {
    testWidgets(
      'plain Enter inserts exactly one newline and does not send (T1\')',
      (tester) async {
        int sendCount = 0;
        String? lastValue;
        await tester.pumpWidget(
          _buildWidget(
            initialValue: 'hello',
            onValueChanged: (v) => lastValue = v,
            onSend: (v) async => sendCount++,
          ),
        );
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        expect(sendCount, 0);
        expect(lastValue, 'hello\n');
      },
    );

    testWidgets('Ctrl+Enter sends once without inserting a newline (T2\')', (
      tester,
    ) async {
      int sendCount = 0;
      String? sentValue;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (_) {},
          onSend: (v) async {
            sentValue = v;
            sendCount++;
          },
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(sendCount, 1);
      expect(sentValue, 'hello');
      expect(sentValue, isNot(contains('\n')));
    });

    testWidgets('Enter while composing is ignored, Ctrl+Enter is consumed (T3)', (
      tester,
    ) async {
      int sendCount = 0;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: '',
          onValueChanged: (_) {},
          onSend: (v) async => sendCount++,
        ),
      );
      await tester.pump();

      // Simulate IME composition: set composing range to a non-collapsed range.
      final TextField textField = tester.widget<TextField>(
        find.byType(TextField),
      );
      final TextEditingController controller = textField.controller!;
      controller.value = const TextEditingValue(
        text: '中',
        composing: TextRange(start: 0, end: 1),
      );
      await tester.pump();

      // composing 中 plain Enter → 让给 IME（忽略、保持输入）
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(sendCount, 0);
      expect(controller.text, '中');

      // composing 中 Ctrl+Enter → handled 消费（既不发送也不换行）
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(sendCount, 0);
      expect(controller.text, '中');
    });

    testWidgets('Cmd+Enter (meta) sends once (T4)', (tester) async {
      int sendCount = 0;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (_) {},
          onSend: (v) async => sendCount++,
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();

      expect(sendCount, 1);
    });

    testWidgets('Execute button sends once (T5)', (tester) async {
      int sendCount = 0;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (_) {},
          onSend: (v) async => sendCount++,
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Execute'));
      await tester.pump();

      expect(sendCount, 1);
    });

    testWidgets('Shift+Enter inserts newline (backward compatibility, T6)', (
      tester,
    ) async {
      int sendCount = 0;
      String? lastValue;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (v) => lastValue = v,
          onSend: (v) async => sendCount++,
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();

      expect(sendCount, 0);
      expect(lastValue, contains('\n'));
    });

    testWidgets('numpadEnter inserts newline and Ctrl+numpadEnter sends (T7)', (
      tester,
    ) async {
      int sendCount = 0;
      String? lastValue;
      String? sentValue;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (v) => lastValue = v,
          onSend: (v) async {
            sentValue = v;
            sendCount++;
          },
        ),
      );
      await tester.pump();

      // numpadEnter → 插入换行、不发送
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      expect(sendCount, 0);
      expect(lastValue, contains('\n'));

      // Ctrl+numpadEnter → 发送
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(sendCount, 1);
      expect(sentValue, 'hello\n');
    });

    testWidgets('Ctrl+Enter while sending does not send again (T8)', (
      tester,
    ) async {
      final completer = Completer<void>();
      int sendCount = 0;
      await tester.pumpWidget(
        _buildWidget(
          initialValue: 'hello',
          onValueChanged: (_) {},
          onSend: (v) async {
            sendCount++;
            return completer.future;
          },
        ),
      );
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      // 发送中（onSend 未完成）再次 Ctrl+Enter → 防止重复发送
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      expect(sendCount, 1);

      completer.complete();
      await tester.pump();
    });

    testWidgets(
      'Enter repeat inserts newline continuously; Ctrl+Enter repeat does not resend (T9)',
      (tester) async {
        int sendCount = 0;
        String? lastValue;
        await tester.pumpWidget(
          _buildWidget(
            initialValue: 'hello',
            onValueChanged: (v) => lastValue = v,
            onSend: (v) async => sendCount++,
          ),
        );
        await tester.pump();

        // 长按 Enter（KeyDown + KeyRepeat×2）→ 连续换行、不发送
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        expect(sendCount, 0);
        expect(lastValue, 'hello\n\n\n');

        // Ctrl+Enter 重复（KeyRepeat）→ 不重发、也不换行
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(sendCount, 0);
        expect(lastValue, 'hello\n\n\n');
      },
    );
  });

  testWidgets(
    'Hint covers both ways to send: Execute button and Ctrl/Cmd+Enter (T10)',
    (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      await tester.pumpWidget(
        _buildWidget(onValueChanged: (_) {}, onSend: (_) async {}),
      );
      await tester.pump();

      final field = tester.widget<TextField>(find.byType(TextField));
      final hint = field.decoration!.hintText!;
      expect(hint, l10n.termCommandHint);
      expect(hint, contains(l10n.termExecute));
      expect(hint, contains('Ctrl/Cmd+Enter'));
    },
  );
}
