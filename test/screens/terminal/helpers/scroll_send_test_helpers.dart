// P5 辅助文件：scrollSend 测试专用常量与工具函数（H3）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_text_view.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/terminal_zoom.dart';

/// 1 tick = `_lineHeight × 1.5` = (fontSize 10 × 1.4) × 1.5 = 21.0px。
/// 固定 fontSize 10、adjustMode 'none'，使整数倍换算无浮点误差、
/// 能精确换算为 tick 数。
const double kTickPx = 21.0;

const kFixedFontSettings = AppSettings(
  keepScreenOn: false,
  adjustMode: 'none',
  fontSize: 10.0,
);

const kKeySendSettings = AppSettings(
  keepScreenOn: false,
  adjustMode: 'none',
  fontSize: 10.0,
  scrollSendInput: 'key',
);

/// 验证 scrollSend 自适应缩放用：从最大缩放 5.0 开始。
const kFitZoomSettings = AppSettings(
  keepScreenOn: false,
  adjustMode: 'none',
  fontSize: 10.0,
  zoomFactor: kMaxZoomFactor,
  autoFitZoomOnScrollSend: true,
);

dynamic stateOf(WidgetTester tester) =>
    tester.state(find.byType(TerminalScreen));

TerminalMode mode(WidgetTester tester) =>
    tester.widget<AnsiTextView>(find.byType(AnsiTextView)).mode;

/// 获取当前设置 provider 状态中的 zoomFactor。
double currentZoom(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(TerminalScreen)),
  );
  return container.read(settingsProvider).zoomFactor;
}

/// 点击设置菜单 → 模式 ListTile 切换模式。
Future<void> enterMode(WidgetTester tester, String modeLabel) async {
  await tester.tap(find.byIcon(Icons.settings));
  await tester.pumpAndSettle();
  await tester.tap(find.text(modeLabel));
  await tester.pumpAndSettle();
}

/// 在 scrollSend 中向上拖拽指定 tick 数并累积。
Future<void> dragUpTicks(WidgetTester tester, int ticks) async {
  final center = tester.getCenter(find.byType(AnsiTextView));
  final gesture = await tester.startGesture(center);
  await gesture.moveBy(Offset(0, -kTickPx * ticks));
  await tester.pump();
  await gesture.up();
  await tester.pump();
}

/// 验证设置菜单中对应模式的 ListTile 处于选中态（带 check 图标）。
void expectSelectedMode(WidgetTester tester, String label, bool selected) {
  final tile = find.ancestor(
    of: find.text(label),
    matching: find.byType(ListTile),
  );
  expect(
    find.descendant(of: tile, matching: find.byIcon(Icons.check)),
    selected ? findsOneWidget : findsNothing,
    reason: '$label 处于${selected ? '选中' : '未选中'}状态',
  );
}
