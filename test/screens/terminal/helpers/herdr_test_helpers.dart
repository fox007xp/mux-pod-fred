// P5 helper: herdr 测试通用的连接生成、监视读取、pump / 交互辅助（H2）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/backend/backend_type.dart';
import 'package:flutter_muxpod/services/backend/multiplexer_config.dart';
import '../../../helpers/fake_ssh_client.dart';
import '../../../helpers/terminal_test_scaffold.dart';
import 'dart:async';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';
import 'herdr_snapshot_fixtures.dart';

Connection herdrConnection() {
  return Connection(
    id: 'test-conn',
    name: 'Herdr Server',
    host: 'testhost',
    port: 22,
    username: 'user',
    multiplexer: const MultiplexerConfig(backend: BackendType.herdr),
    createdAt: DateTime(2025, 1, 1),
  );
}

// A8 最小监视的测试: 通过 `@visibleForTesting` 钩子
// （herdrSwitchEventsForTesting）读取 `_TerminalScreenState` 的环形缓冲区。
// 事件字符串带 `[HerdrSwitch]` 前缀，与 debugPrint
// 输出的字符串一致。
List<String> herdrSwitchEvents(WidgetTester tester) {
  final dynamic state = tester.state(find.byType(TerminalScreen));
  return List<String>.from(state.herdrSwitchEventsForTesting());
}

// M2: pane indicator（右上角小地图）的绘制判定。因 `_PaneLayoutPainter` 是
// `terminal_screen.dart` 的 private 类，用 runtimeType 名定位。
Finder paneIndicatorPainter() => find.byWidgetPredicate(
  (w) =>
      w is CustomPaint &&
      w.painter.runtimeType.toString() == '_PaneLayoutPainter',
);

/// 启动并返回 herdr（mutation 已放开）的终端。
Future<FakeSshClient> pumpHerdrTerminal(
  WidgetTester tester, {
  Map<String, String> execOutputs = const {},
  Map<String, int> execExitCodes = const {},
  Map<String, List<String>> execOutputQueues = const {},
  Map<String, Exception> execExceptions = const {},
}) async {
  final client = await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: herdrConnection(),
    sessionName: 'lab-ws1',
    execOutputs: {
      'herdr api snapshot': kHerdrSnapshotFixture,
      'herdr pane read': 'hello\n',
      ...execOutputs,
    },
    execExitCodes: execExitCodes,
    execOutputQueues: execOutputQueues,
    execExceptions: execExceptions,
    settle: false,
  );
  // 只推进首次连接 + 首次轮询。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  expect(find.text('Pane 1'), findsOneWidget);
  return client;
}

/// 启动 herdr（mutation 已放开）的终端并打开 pane 选择器。
Future<void> pumpHerdrAndOpenPaneSelector(
  WidgetTester tester, {
  Map<String, String> execOutputs = const {},
  FakeImageTransferNotifier? imageTransferNotifier,
}) async {
  await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: herdrConnection(),
    sessionName: 'lab-ws1',
    execOutputs: {
      'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
      'herdr pane read': 'hello\n',
      ...execOutputs,
    },
    imageTransferNotifier: imageTransferNotifier,
    settle: false,
  );

  // 点击 pane 段（'Pane 1'）→ pane 选择器（第 3 层）。
  await tester.tap(find.text('Pane 1'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('Select Pane'), findsOneWidget);
}

/// 启动 herdr（mutation 已放开）的终端并打开 tab 选择器。
/// 返回 [FakeSshClient] 用于命令验证。
Future<FakeSshClient> pumpHerdrAndOpenTabSelector(
  WidgetTester tester, {
  Map<String, String> execOutputs = const {},
}) async {
  final client = await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: herdrConnection(),
    sessionName: 'lab-ws1',
    execOutputs: {
      'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
      'herdr pane read': 'hello\n',
      ...execOutputs,
    },
    settle: false,
  );

  // 点击 tab 段（真实标签 '1'）→ tab 选择器（第 2 层）。
  await tester.tap(find.text('1'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('Select Window'), findsOneWidget);
  return client;
}

Future<FakeSshClient> pumpHerdrAndOpenWorkspaceSelector(
  WidgetTester tester, {
  Map<String, String> execOutputs = const {},
  Map<String, List<String>> execOutputQueues = const {},
  FakeSshClient Function()? clientFactory,
}) async {
  final client = await TerminalTestScaffold.pumpTerminalScreen(
    tester,
    connection: herdrConnection(),
    sessionName: 'lab-ws1',
    execOutputs: {
      'herdr api snapshot': kHerdrSnapshotWithLayoutFixture,
      'herdr pane read': 'hello\n',
      ...execOutputs,
    },
    execOutputQueues: execOutputQueues,
    clientFactory: clientFactory,
    settle: false,
  );

  // 点击 workspace 段（标签 'lab-ws1'）→ workspace 选择器。
  await tester.tap(find.text('lab-ws1'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('Select Session'), findsOneWidget);
  return client;
}

/// 点击 pane 选择器头部的 Resize（tooltip 'Resize Pane'），
/// 推进到选择模态框（[PaneChooserDialog]）显示为止。
Future<void> tapHeaderResizeAndOpenChooser(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Resize Pane'));
  // `_closeSelectorThen` 的 200ms 延迟后打开选择模态框。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump(const Duration(milliseconds: 100));
  expect(find.text('Resize Pane'), findsOneWidget);
}

/// 通过选择模态框的 Resize 按钮进入调整大小对话框
/// （[HerdrResizePaneDialog]）（对话框串联、R7）。
Future<void> tapChooserResize(WidgetTester tester) async {
  await tester.tap(find.text('Resize'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
}

/// 在调整大小对话框（绝对值 UI）中，用 Cols/Rows 的 ◀▶ 步进器或绝对值预设
/// 设定目标尺寸，点击 Resize 按钮确认，
/// 一直推进到发出 resize 命令为止。
///
/// - [colsPlus] / [colsMinus]: Cols 的 ▶ / ◀ 点击次数（.first 为 Cols 侧）
/// - [rowsPlus] / [rowsMinus]: Rows 的 ▶ / ◀ 点击次数（.last 为 Rows 侧）
/// - [presetLabel]: 指定时点击预设 chip（例: '80x24 (Standard)'）
Future<void> tapResizeDialogAndConfirm(
  WidgetTester tester, {
  int colsPlus = 0,
  int colsMinus = 0,
  int rowsPlus = 0,
  int rowsMinus = 0,
  String? presetLabel,
}) async {
  if (presetLabel != null) {
    await tester.tap(find.text(presetLabel));
    await tester.pump();
  } else {
    for (var i = 0; i < colsPlus; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right).first);
      await tester.pump();
    }
    for (var i = 0; i < colsMinus; i++) {
      await tester.tap(find.byIcon(Icons.chevron_left).first);
      await tester.pump();
    }
    for (var i = 0; i < rowsPlus; i++) {
      await tester.tap(find.byIcon(Icons.chevron_right).last);
      await tester.pump();
    }
    for (var i = 0; i < rowsMinus; i++) {
      await tester.tap(find.byIcon(Icons.chevron_left).last);
      await tester.pump();
    }
  }
  await tester.tap(find.text('Resize'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
}

/// 启动 herdr（mutation 已放开）的终端并打开 workspace 选择器
/// （相当于 Select Session）。返回 [FakeSshClient] 用于命令验证。
/// [ManagedPtyProcess] 的 UI 测试用 fake（验证成功路径的 bridge）。
class UiFakeManagedPty implements ManagedPtyProcess {
  final StreamController<void> _doneController =
      StreamController<void>.broadcast();
  final List<(int, int)> resizes = [];

  @override
  Stream<void> get done => _doneController.stream;

  @override
  int? get exitCode => null;

  @override
  String? get exitSignalName => null;

  @override
  String get stderrTail => '';

  @override
  void resize(int cols, int rows) => resizes.add((cols, rows));

  @override
  Future<void> close() async {}
}

/// 让 [SshClient.startManagedPty] 成功的 fake（模拟启动 hidden TUI）。
class StartPtyResizeClient extends FakeSshClient {
  final List<UiFakeManagedPty> managedProcesses = [];

  @override
  Future<ManagedPtyProcess> startManagedPty(
    String command, {
    required int cols,
    required int rows,
  }) async {
    final p = UiFakeManagedPty();
    managedProcesses.add(p);
    return p;
  }
}

/// 从 `herdr pane resize` 命令字符串解析 `--amount` 的值。
///
/// 实现（herdr_commands.dart）直接把 `amount.toString()` 字符串化，
/// 因此可能出现浮点误差（例: 0.020000000000000018）。期望值比对
/// 解析该实测值后用 `closeTo` 进行（测试策略、基于实测）。
double? amountOf(String command) {
  final match = RegExp(r'--amount ([-0-9.eE+]+)').firstMatch(command);
  return match == null ? null : double.parse(match.group(1)!);
}

/// 以期望的方向、目标 pane、相对量（[expectedAmount] 与 closeTo）
/// 判定是否已发出 `herdr pane resize` 命令。
bool hasResizeCommand(
  List<String> commands, {
  required String direction,
  required String paneId,
  required double expectedAmount,
}) {
  return commands.any((c) {
    if (!c.startsWith('herdr pane resize')) return false;
    if (!c.contains('--direction $direction')) return false;
    if (!c.contains('--pane $paneId')) return false;
    final amount = amountOf(c);
    return amount != null && (amount - expectedAmount).abs() < 1e-9;
  });
}
