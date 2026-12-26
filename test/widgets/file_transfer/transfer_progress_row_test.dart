import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/services/sftp/transfer_format.dart';
import 'package:flutter_muxpod/services/sftp/transfer_progress.dart';
import 'package:flutter_muxpod/widgets/file_transfer/transfer_progress_row.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TransferProgress', () {
    test('fraction: totalBytes>0 时返回 0-1', () {
      const p = TransferProgress(doneBytes: 500, totalBytes: 1000);
      expect(p.fraction, closeTo(0.5, 0.0001));
    });

    test('fraction: totalBytes=0（大小未知）时为 null', () {
      const p = TransferProgress(doneBytes: 500, totalBytes: 0);
      expect(p.fraction, isNull);
    });

    test('percent: 由 fraction 四舍五入到 0-100', () {
      const p = TransferProgress(doneBytes: 500, totalBytes: 1000);
      expect(p.percent, 50);
    });

    test('percent: 大小未知时为 null', () {
      const p = TransferProgress(doneBytes: 500, totalBytes: 0);
      expect(p.percent, isNull);
    });

    test('copyWith 只覆盖指定字段', () {
      const p = TransferProgress(
        doneBytes: 1,
        totalBytes: 10,
        bytesPerSec: 2.0,
      );
      final p2 = p.copyWith(doneBytes: 5);
      expect(p2.doneBytes, 5);
      expect(p2.totalBytes, 10);
      expect(p2.bytesPerSec, 2.0);
    });

    test('fromBytes 由累计字节生成（进度管理的基础）', () {
      final p = TransferProgress.fromBytes(300, totalBytes: 600);
      expect(p.doneBytes, 300);
      expect(p.totalBytes, 600);
      expect(p.fraction, closeTo(0.5, 0.0001));
    });

    test('fromFraction 为 UI 显示大致还原 fraction', () {
      final p = TransferProgress.fromFraction(0.25);
      expect(p.fraction, closeTo(0.25, 0.001));
      expect(p.percent, 25);
    });
  });

  group('TransferSpeedEma', () {
    test('首次 update 返回 0', () {
      final ema = TransferSpeedEma();
      expect(ema.update(1024), 0);
    });

    test('恒定速率（注入 clock）下得到期望速度', () {
      // t0: 首次（返回 0）→ t1: +1024B / 1s → t2: +1024B / 1s
      final times = <DateTime>[
        DateTime(2024, 1, 1, 0, 0, 0),
        DateTime(2024, 1, 1, 0, 0, 1),
        DateTime(2024, 1, 1, 0, 0, 2),
      ];
      var i = 0;
      final ema = TransferSpeedEma(clock: () => times[i]);
      expect(ema.update(0, now: times[i++]), 0); // 首次
      // t1: instant = 1024/1 = 1024（_speed==0 → 采用 instant）
      expect(ema.update(1024, now: times[i++]), closeTo(1024, 0.0001));
      // t2: EMA = 0.3*1024 + 0.7*1024 = 1024（恒定速率下 EMA 也收敛到 1024）
      expect(ema.update(2048, now: times[i++]), closeTo(1024, 0.0001));
    });

    test('reset 清空状态后下次返回 0', () {
      final times = <DateTime>[
        DateTime(2024, 1, 1, 0, 0, 0),
        DateTime(2024, 1, 1, 0, 0, 1),
        DateTime(2024, 1, 1, 0, 0, 2),
      ];
      var i = 0;
      final ema = TransferSpeedEma(clock: () => times[i]);
      ema.update(0, now: times[i++]);
      ema.update(1024, now: times[i++]);
      ema.reset();
      expect(ema.update(2048, now: times[i++]), 0); // reset 后首次为 0
    });
  });

  group('formatTransferSpeed', () {
    test('B/s、KB/s、MB/s、GB/s 共 4 档', () {
      expect(formatTransferSpeed(500), '500.0 B/s');
      expect(formatTransferSpeed(1024), '1.0 KB/s');
      expect(formatTransferSpeed(2 * 1024 * 1024), '2.0 MB/s');
      expect(formatTransferSpeed(3 * 1024 * 1024 * 1024), '3.0 GB/s');
    });
  });

  group('TransferProgressRow', () {
    Future<void> pumpRow(
      WidgetTester tester, {
      required TransferProgress progress,
      String? label,
      VoidCallback? onCancel,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TransferProgressRow(
              progress: progress,
              label: label,
              onCancel: onCancel,
            ),
          ),
        ),
      );
    }

    testWidgets('有 fraction 时为 determinate 显示、onCancel 为 null 时不显示取消', (
      tester,
    ) async {
      await pumpRow(
        tester,
        progress: const TransferProgress(
          doneBytes: 512,
          totalBytes: 1024,
          bytesPerSec: 1024,
        ),
        label: 'file.txt',
      );
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(indicator.value, closeTo(0.5, 0.0001));
      // 因 onCancel 为 null，取消按钮不显示
      expect(find.byIcon(Icons.close), findsNothing);
      // 显示 label
      expect(find.text('file.txt'), findsOneWidget);
    });

    testWidgets('fraction 为 null（大小未知）时为不确定显示、显示取消', (tester) async {
      var cancelled = false;
      await pumpRow(
        tester,
        progress: const TransferProgress(doneBytes: 100, totalBytes: 0),
        onCancel: () => cancelled = true,
      );
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(indicator.value, isNull); // 不确定显示
      final cancelButton = find.byIcon(Icons.close);
      expect(cancelButton, findsOneWidget);
      await tester.tap(cancelButton);
      expect(cancelled, isTrue);
    });
  });
}
