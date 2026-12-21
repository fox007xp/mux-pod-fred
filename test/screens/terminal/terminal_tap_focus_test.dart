// 点终端后的焦点归属：直接输入开启时，键盘应保持/恢复，不能被终端抢走焦点。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';

import '../../helpers/terminal_test_scaffold.dart';

const _directInputSettings = AppSettings(
  keepScreenOn: false,
  adjustMode: 'none',
  fontSize: 10.0,
  directInputEnabled: true,
);

void main() {
  testWidgets('直接输入开启：键盘已收起时点终端，焦点回到直接输入框', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: _directInputSettings,
    );

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final focusNode = tester.widget<TextField>(field).focusNode!;
    // 进入终端时焦点在终端自身（不自动弹键盘）。
    expect(focusNode.hasFocus, isFalse);

    await tester.tap(find.byType(AnsiTextView));
    // 失焦后下一帧重新聚焦，再下一帧框架重建输入连接。
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
  });

  testWidgets('直接输入开启：键盘开着时点终端，焦点不丢', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: _directInputSettings,
    );

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final focusNode = tester.widget<TextField>(field).focusNode!;

    // 先点输入框把键盘打开。
    await tester.tap(field);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.tap(find.byType(AnsiTextView));
    // 失焦后下一帧重新聚焦，再下一帧框架重建输入连接。
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
  });

  testWidgets('直接输入开启：轮询更新不会把焦点从输入框抢走', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: _directInputSettings,
      settle: false,
    );

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final focusNode = tester.widget<TextField>(field).focusNode!;

    await tester.tap(field);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    // 轮询持续刷新终端内容（终端视图反复重建），焦点应一直在输入框。
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(focusNode.hasFocus, isTrue);
  });

  testWidgets('直接输入开启：键盘被系统收起后点终端，重新显示键盘', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: _directInputSettings,
    );

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final focusNode = tester.widget<TextField>(field).focusNode!;

    await tester.tap(field);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);

    // 模拟系统收起键盘（焦点仍在输入框）。
    tester.testTextInput.hide();
    tester.testTextInput.log.clear();

    await tester.tap(find.byType(AnsiTextView));
    // 失焦后下一帧重新聚焦，再下一帧框架重建输入连接。
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
    final methods = tester.testTextInput.log.map((call) => call.method);
    expect(methods, contains('TextInput.setClient'));
    expect(methods, contains('TextInput.show'));
  });

  testWidgets('直接输入开启：输入连接被输入法关闭后点终端，重建连接并显示键盘', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: _directInputSettings,
    );

    final field = find.byType(TextField);
    expect(field, findsOneWidget);
    final focusNode = tester.widget<TextField>(field).focusNode!;

    await tester.tap(field);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    // 输入法关闭输入连接（焦点仍在输入框）。
    tester.testTextInput.closeConnection();
    await tester.pump();
    tester.testTextInput.log.clear();

    await tester.tap(find.byType(AnsiTextView));
    // 失焦后下一帧重新聚焦，再下一帧框架重建输入连接。
    await tester.pump();
    await tester.pump();

    expect(focusNode.hasFocus, isTrue);
    final methods = tester.testTextInput.log.map((call) => call.method);
    expect(methods, contains('TextInput.setClient'));
    expect(methods, contains('TextInput.show'));
  });

  testWidgets('直接输入关闭：点终端不产生直接输入焦点请求', (tester) async {
    await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      settings: const AppSettings(
        keepScreenOn: false,
        adjustMode: 'none',
        fontSize: 10.0,
        directInputEnabled: false,
      ),
    );

    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byType(AnsiTextView));
    // 失焦后下一帧重新聚焦，再下一帧框架重建输入连接。
    await tester.pump();
    await tester.pump();

    // 终端自身持有焦点（物理键盘路径），没有输入框。
    expect(find.byType(TextField), findsNothing);
    expect(FocusManager.instance.primaryFocus, isNotNull);
  });
}
