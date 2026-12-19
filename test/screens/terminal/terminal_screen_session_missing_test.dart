// 指定的会话在服务器上已不存在时先确认：选"新建"才创建，选"取消"不创建并退出终端页。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';

import '../../helpers/fake_ssh_client.dart';
import '../../helpers/terminal_test_scaffold.dart';

/// fake client 收到的建会话命令（new-session）。
List<String> _createSessionCommands(FakeSshClient client) =>
    client.execCommands.where((c) => c.contains('new-session')).toList();

void main() {
  const missingName = '不存在的名字';

  testWidgets('指定的会话已不存在时先弹确认框，不自动新建', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: missingName,
    );

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Session not found'), findsOneWidget);
    expect(find.textContaining(missingName), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    expect(_createSessionCommands(client), isEmpty);
  });

  testWidgets('选"新建"后才创建同名会话', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: missingName,
    );

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(_createSessionCommands(client), [contains(missingName)]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(TerminalScreen), findsOneWidget);
  });

  testWidgets('选"取消"不创建会话并退出终端页', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: missingName,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(_createSessionCommands(client), isEmpty);
    expect(find.byType(TerminalScreen), findsNothing);
  });

  // R15：这个确认框必须明确选一个。点外面或按返回键如果关掉它，会被当成"取消"
  // 而退出终端页。
  testWidgets('点对话框外面不关闭', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: missingName,
    );

    // 对话框外面（左上角的遮罩区域）
    await tester.tapAt(const Offset(20, 300));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(TerminalScreen), findsOneWidget);
    expect(_createSessionCommands(client), isEmpty);
  });

  testWidgets('按返回键不关闭，也不退出终端页', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: missingName,
    );

    // 连按两次：都不能关掉对话框，也不能把对话框下面的终端页退掉
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(TerminalScreen), findsOneWidget);
    expect(_createSessionCommands(client), isEmpty);
  });

  testWidgets('指定的会话存在时不弹确认框', (tester) async {
    final client = await TerminalTestScaffold.pumpTerminalScreen(
      tester,
      sessionName: 'mysession',
    );

    expect(find.byType(AlertDialog), findsNothing);
    expect(_createSessionCommands(client), isEmpty);
  });
}
