// P4 回归测试（parity 下载 SnackBar）: 固定住「非 phase 迁移的进度
// publish 不会弹出空 SnackBar」（NG-1）。
//
// P4 重构前，`null → DownloadDisplaySpec(message: '', ...)` 的 sentinel
// 替换导致「每次 publish 进度都会显示一个空的 floating SnackBar」。
// 修复后纯函数的 null 会原样传递，transfer flow 的
// `if (display == null) return;` 得以生效。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';

import '../../helpers/terminal_parity_pump.dart';

DownloadItemState _item(String name, {bool completed = false}) {
  return DownloadItemState(
    remotePath: '/remote/$name',
    name: name,
    localPath: '/tmp/dl/$name',
    totalBytes: 300,
    bytesReceived: completed ? 300 : 100,
    isCompleted: completed,
  );
}

void main() {
  group('P4 parity: 下载进度 publish（NG-1）', () {
    testWidgets('没有 phase 迁移的进度 publish 不会弹出空 SnackBar', (tester) async {
      await TerminalParityPump.pumpTerminalScreen(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      // ignore: avoid_dynamic_calls
      final download = container.read(downloadProvider.notifier) as dynamic;

      // 1) 进度 publish（downloading → downloading、同一 phase、items 更新）
      download.emit(
        DownloadState(
          phase: DownloadPhase.downloading,
          items: [_item('a.bin')],
        ),
      );
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);

      // 2) 再次 publish 进度（继续更新 items）→ 仍然没有空 SnackBar
      download.emit(
        DownloadState(
          phase: DownloadPhase.downloading,
          items: [_item('a.bin', completed: true), _item('b.bin')],
        ),
      );
      await tester.pump();
      expect(
        find.byType(SnackBar),
        findsNothing,
        reason: '没有 phase 迁移（仅进度）时不显示 SnackBar',
      );
    });

    testWidgets('phase 迁移（completed）时正常显示 SnackBar', (tester) async {
      await TerminalParityPump.pumpTerminalScreen(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TerminalScreen)),
      );
      // ignore: avoid_dynamic_calls
      final download = container.read(downloadProvider.notifier) as dynamic;

      download.emit(
        DownloadState(
          phase: DownloadPhase.downloading,
          items: [_item('a.bin')],
        ),
      );
      await tester.pump();

      // 迁移到 completed（全部成功）phase → 出现完成 SnackBar（证明监听器仍活着）
      download.emit(
        DownloadState(
          phase: DownloadPhase.completed,
          items: [_item('a.bin', completed: true)],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byType(SnackBar),
        findsOneWidget,
        reason: '只在 phase 迁移时显示 SnackBar',
      );
    });
  });
}
