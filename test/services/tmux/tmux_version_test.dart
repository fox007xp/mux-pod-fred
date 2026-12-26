import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/tmux/tmux_version.dart';

void main() {
  group('TmuxVersionInfo', () {
    group('parse', () {
      test('能解析标准版本字符串', () {
        final result = TmuxVersionInfo.parse('tmux 3.4');
        expect(result, isNotNull);
        expect(result!.major, 3);
        expect(result.minor, 4);
      });

      test('能解析带后缀的版本字符串', () {
        final result = TmuxVersionInfo.parse('tmux 2.9a');
        expect(result, isNotNull);
        expect(result!.major, 2);
        expect(result.minor, 9);
      });

      test('能解析较旧版本号', () {
        final result = TmuxVersionInfo.parse('tmux 1.8');
        expect(result, isNotNull);
        expect(result!.major, 1);
        expect(result.minor, 8);
      });

      test('能解析不带后缀的版本号', () {
        final result = TmuxVersionInfo.parse('tmux 2.9');
        expect(result, isNotNull);
        expect(result!.major, 2);
        expect(result.minor, 9);
      });

      test('空字符串返回 null', () {
        expect(TmuxVersionInfo.parse(''), isNull);
      });

      test('不包含 tmux 的字符串返回 null', () {
        expect(TmuxVersionInfo.parse('not-tmux'), isNull);
      });

      test('没有版本号时返回 null', () {
        expect(TmuxVersionInfo.parse('tmux'), isNull);
      });

      test('非法版本号返回 null', () {
        expect(TmuxVersionInfo.parse('tmux abc'), isNull);
      });
    });

    group('supportsResizeWindow', () {
      test('2.9 受支持', () {
        expect(const TmuxVersionInfo(2, 9).supportsResizeWindow, isTrue);
      });

      test('2.8 不受支持', () {
        expect(const TmuxVersionInfo(2, 8).supportsResizeWindow, isFalse);
      });

      test('3.0 受支持', () {
        expect(const TmuxVersionInfo(3, 0).supportsResizeWindow, isTrue);
      });

      test('1.8 不受支持', () {
        expect(const TmuxVersionInfo(1, 8).supportsResizeWindow, isFalse);
      });
    });

    group('supportsResizePaneToSize', () {
      test('1.7 受支持', () {
        expect(const TmuxVersionInfo(1, 7).supportsResizePaneToSize, isTrue);
      });

      test('1.6 不受支持', () {
        expect(const TmuxVersionInfo(1, 6).supportsResizePaneToSize, isFalse);
      });

      test('2.0 受支持', () {
        expect(const TmuxVersionInfo(2, 0).supportsResizePaneToSize, isTrue);
      });
    });

    group('toString', () {
      test('格式化为正确的字符串形式', () {
        expect(const TmuxVersionInfo(3, 4).toString(), 'tmux 3.4');
        expect(const TmuxVersionInfo(2, 9).toString(), 'tmux 2.9');
      });
    });

    group('equality', () {
      test('相同版本相等', () {
        expect(const TmuxVersionInfo(3, 4), const TmuxVersionInfo(3, 4));
      });

      test('不同版本不相等', () {
        expect(
          const TmuxVersionInfo(3, 4) == const TmuxVersionInfo(3, 5),
          isFalse,
        );
        expect(
          const TmuxVersionInfo(2, 4) == const TmuxVersionInfo(3, 4),
          isFalse,
        );
      });

      test('相同版本的 hashCode 一致', () {
        expect(
          const TmuxVersionInfo(3, 4).hashCode,
          const TmuxVersionInfo(3, 4).hashCode,
        );
      });
    });
  });
}
