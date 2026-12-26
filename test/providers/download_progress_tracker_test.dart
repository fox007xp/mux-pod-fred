import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/download_progress_tracker.dart';

void main() {
  group('DownloadProgressTracker 抽稀判定', () {
    test('首个采样会 publish，速度标签为 0', () {
      final tracker = DownloadProgressTracker();
      final t = DateTime(2024, 1, 1, 0, 0, 0);

      final sample = tracker.update(1024, 1024, t);

      expect(sample.shouldPublish, isTrue);
      expect(sample.cumulative, 1024);
      expect(sample.speedLabel, '0.0 B/s');
    });

    test('抽稀窗口（100ms）内的采样不会 publish', () {
      final tracker = DownloadProgressTracker(
        progressThrottle: const Duration(milliseconds: 100),
      );
      var t = DateTime(2024, 1, 1, 0, 0, 0);
      tracker.update(0, 0, t);

      // 99ms 之后: 未 publish。
      t = t.add(const Duration(milliseconds: 99));
      final sample = tracker.update(1024, 1024, t);

      expect(sample.shouldPublish, isFalse);
      expect(sample.speedLabel, isEmpty);
      expect(sample.cumulative, 1024);
    });

    test('过了抽稀窗口（100ms）后的采样会 publish 并计算速度', () {
      final tracker = DownloadProgressTracker(
        progressThrottle: const Duration(milliseconds: 100),
      );
      var t = DateTime(2024, 1, 1, 0, 0, 0);
      tracker.update(0, 0, t);

      // 1000ms 之后 500 bytes: 500 B/s。
      t = t.add(const Duration(milliseconds: 1000));
      final sample = tracker.update(500, 500, t);

      expect(sample.shouldPublish, isTrue);
      expect(sample.speedLabel, '500.0 B/s');
    });

    test('EMA 以 α=0.3 平滑（第 2 个采样的值为实测值）', () {
      final tracker = DownloadProgressTracker(progressThrottle: Duration.zero);
      var t = DateTime(2024, 1, 1, 0, 0, 0);
      tracker.update(0, 0, t);

      t = t.add(const Duration(milliseconds: 1000));
      final s1 = tracker.update(500, 500, t);
      // 首个真实采样直接采用 instant（500 B/s）。
      expect(s1.speedLabel, '500.0 B/s');

      t = t.add(const Duration(milliseconds: 1000));
      final s2 = tracker.update(1050, 1050, t);
      // 第 2 次: instant=550、EMA=0.3*550+0.7*500=515。
      expect(s2.speedLabel, '515.0 B/s');
    });

    test('reset 之后按首个采样处理，速度从 0 重新开始', () {
      final tracker = DownloadProgressTracker(progressThrottle: Duration.zero);
      var t = DateTime(2024, 1, 1, 0, 0, 0);
      tracker.update(0, 0, t);
      t = t.add(const Duration(milliseconds: 1000));
      tracker.update(500, 500, t);

      tracker.reset();
      t = t.add(const Duration(milliseconds: 1000));
      final sample = tracker.update(1000, 1000, t);

      // reset 之后的首个采样速度为 0。
      expect(sample.shouldPublish, isTrue);
      expect(sample.speedLabel, '0.0 B/s');
    });
  });
}
