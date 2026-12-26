import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

/// 下载传输 SnackBar 提示规格（T12）的单元测试。
///
/// 验证对象（实现計画 §L2-2 SnackBar / Phase 4 #12）:
/// - 仅在 **phase 发生变化时**返回提示（进度 publish 或回到 idle 时不触发）
/// - completed（全部成功）：绿色 + 完成文案（「打开」动作已废弃）
/// - completed（部分失败）：红色 + 汇总（成功 a / 失败 b / 跳过 c）
/// - cancelled: 中立（既定色）
/// - error：红色 + 错误文案 + 汇总
///
/// 界面展示（ScaffoldMessenger）由 terminal_screen 的 _ensureDownloadListener 负责，
/// 本测试只验证提示逻辑（纯函数），避免 pump 整个 TerminalScreen 带来的
/// google_fonts / connectivity 等副作用。
DownloadItemState _item(
  String name, {
  bool isCompleted = false,
  bool isError = false,
  bool isSkipped = false,
}) {
  return DownloadItemState(
    remotePath: '/remote/$name',
    name: name,
    localPath: '/tmp/dl/$name',
    totalBytes: 300,
    bytesReceived: isCompleted ? 300 : 0,
    isCompleted: isCompleted,
    isError: isError,
    isSkipped: isSkipped,
    errorMessage: isError ? 'boom' : null,
  );
}

void main() {
  final en = l10nForLanguage('en');

  group('downloadSnackBarDisplay（T12、仅 phase 变化时触发）', () {
    test('无 phase 变化（进度 publish）时返回 null', () {
      final state = DownloadState(
        phase: DownloadPhase.downloading,
        items: [_item('a.bin')],
      );
      // 相同 phase（进度更新）不触发
      expect(
        downloadSnackBarDisplay(en, state, DownloadPhase.downloading),
        isNull,
      );
    });

    test(
      '从 idle / selecting / downloading / awaitingOverwrite 出发若未到目标状态则返回 null',
      () {
        final idle = const DownloadState(phase: DownloadPhase.idle);
        expect(
          downloadSnackBarDisplay(en, idle, DownloadPhase.completed),
          isNull,
        );
        expect(
          downloadSnackBarDisplay(
            en,
            const DownloadState(phase: DownloadPhase.selecting),
            DownloadPhase.idle,
          ),
          isNull,
        );
      },
    );

    test('completed（全部成功）：绿色 + 完成文案（无「打开」动作）', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        items: [_item('a.bin', isCompleted: true)],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(display!.message, 'Download complete');
      expect(display.backgroundColor, DesignColors.success);
    });

    test('completed（部分失败）：红色 + 汇总（成功a/失败b/跳过c）', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        errorMessage: 'Download failed',
        items: [
          _item('a.bin', isCompleted: true),
          _item('b.bin', isError: true),
          _item('c.bin', isSkipped: true),
        ],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(
        display!.message,
        'Download failed（1 succeeded, 1 failed, 1 skipped）',
      );
      expect(display.backgroundColor, DesignColors.error);
    });

    test('cancelled：中性（默认色）+ 取消文案', () {
      final state = DownloadState(
        phase: DownloadPhase.cancelled,
        items: [_item('a.bin')],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(display!.message, 'Download cancelled');
      expect(display.backgroundColor, isNull); // 中立
    });

    test('error：红色 + 错误文案 + 汇总', () {
      final state = DownloadState(
        phase: DownloadPhase.error,
        errorMessage: 'Download failed',
        items: [_item('a.bin', isError: true), _item('b.bin', isSkipped: true)],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(
        display!.message,
        'Download failed（0 succeeded, 1 failed, 1 skipped）',
      );
      expect(display.backgroundColor, DesignColors.error);
    });
  });
}
