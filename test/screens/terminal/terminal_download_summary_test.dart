import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/theme/design_colors.dart';

/// 下载汇总 SnackBar（T16）的单元测试。
///
/// 验证对象（实现计划 §L2-2 SnackBar / Phase 6 #16）:
/// - 批量汇总（成功 a / 失败 b / 跳过 c、fileDownloadResultSummary）在
///   多个条目下也能正确工作
/// - 部分失败时为红色 + 汇总报告（“打开”操作已废弃）
/// - 全部跳过（LOW#3）: 显示汇总而非绿色“Download complete”（中性色）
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

  group('downloadSnackBarDisplay（T16、多条目的批量汇总）', () {
    test('3 条全部成功: 绿色 + 完成文案（“打开”操作已废弃）', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        items: [
          _item('a.bin', isCompleted: true),
          _item('b.bin', isCompleted: true),
          _item('c.bin', isCompleted: true),
        ],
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

    test('部分失败（成功1/失败1/跳过1）: 红色 + 汇总（“打开”操作已废弃）', () {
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

    test('部分失败且成功 0（失败 2）: 红色 + 汇总', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        errorMessage: 'Download failed',
        items: [_item('a.bin', isError: true), _item('b.bin', isError: true)],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(
        display!.message,
        'Download failed（0 succeeded, 2 failed, 0 skipped）',
      );
      expect(display.backgroundColor, DesignColors.error);
    });

    test('全部跳过（成功0/失败0/仅跳过）: 汇总显示、中性色（LOW#3）', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        items: [
          _item('a.bin', isSkipped: true),
          _item('b.bin', isSkipped: true),
        ],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      // 显示汇总而非绿色“Download complete”（成功 0 / 失败 0 / 跳过 2）。
      expect(display!.message, '0 succeeded, 0 failed, 2 skipped');
      expect(display.backgroundColor, isNull); // 中性色
    });

    test('成功 + 跳过混合（有成功）: 绿色 + 完成文案', () {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        items: [
          _item('a.bin', isCompleted: true),
          _item('c.bin', isSkipped: true),
        ],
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

    test('error（多条、失败2/跳过1）: 红色 + 汇总', () {
      final state = DownloadState(
        phase: DownloadPhase.error,
        errorMessage: 'Download failed',
        items: [
          _item('a.bin', isError: true),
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
        'Download failed（0 succeeded, 2 failed, 1 skipped）',
      );
      expect(display.backgroundColor, DesignColors.error);
    });

    test('cancelled（多条）: 中性', () {
      final state = DownloadState(
        phase: DownloadPhase.cancelled,
        items: [_item('a.bin'), _item('b.bin', isCompleted: true)],
      );
      final display = downloadSnackBarDisplay(
        en,
        state,
        DownloadPhase.downloading,
      );

      expect(display, isNotNull);
      expect(display!.message, 'Download cancelled');
      expect(display.backgroundColor, isNull);
    });
  });
}
