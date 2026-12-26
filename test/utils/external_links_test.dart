import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/utils/external_links.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('tryParseExternalHttpUri（scheme 守卫、纯函数）', () {
    test('接受 https / http', () {
      expect(tryParseExternalHttpUri('https://example.com/'), isNotNull);
      expect(tryParseExternalHttpUri('http://example.com/'), isNotNull);
    });

    test('C1: scheme 大小写写法差异（HTTPS: / Http:）因归一化而被接受', () {
      // Uri.tryParse 会把 scheme 归一化为小写，所以不是 fail-closed，而是
      // 作为「允许 scheme 的大写写法」接受（dart 实测值）。
      final httpsUpper = tryParseExternalHttpUri('HTTPS://EXAMPLE.com/PATH');
      expect(httpsUpper, isNotNull);
      expect(httpsUpper!.scheme, 'https');

      final httpMixed = tryParseExternalHttpUri('Http://example.com');
      expect(httpMixed, isNotNull);
      expect(httpMixed!.scheme, 'http');
    });

    test('危险 scheme、不支持的 scheme 返回 null（忽略点击）', () {
      expect(tryParseExternalHttpUri('javascript:alert(1)'), isNull);
      expect(tryParseExternalHttpUri('mailto:a@b.c'), isNull);
      expect(tryParseExternalHttpUri('data:text/html,hi'), isNull);
      expect(tryParseExternalHttpUri('file:///etc/passwd'), isNull);
      // 无 scheme（#anchor、相对引用）
      expect(tryParseExternalHttpUri('#anchor'), isNull);
      expect(tryParseExternalHttpUri('example.com/path'), isNull);
    });

    test('空串、仅空白视为无 scheme 返回 null（dart 实测: parse 本身成功）', () {
      expect(tryParseExternalHttpUri(''), isNull);
      expect(tryParseExternalHttpUri('   '), isNull);
    });

    test('以控制字符开头的字符串解析失败返回 null（dart 实测）', () {
      // 以 BEL / ESC 开头的原始 OSC 8 序列字符串，Uri.tryParse 会
      // 返回 null（不抛异常）。
      expect(tryParseExternalHttpUri('\x07https://example.com'), isNull);
      expect(
        tryParseExternalHttpUri('\x1b]8;;https://example.com\x07'),
        isNull,
      );
      expect(tryParseExternalHttpUri('\x00'), isNull);
    });

    test('URL 结构有效时，路径中的控制字符也会按 scheme 判定被接受（dart 实测）', () {
      // scheme 守卫按 scheme 判定，所以路径中的控制字符
      // 不构成 reject 条件（fail-closed 扩展不纳入一字不变约定）。
      expect(tryParseExternalHttpUri('https://example.com/\x00'), isNotNull);
    });

    test('超长 URI 也被接受（无 URL 长度上限、critic 同意）', () {
      final longUrl = 'https://example.com/${'a' * 100000}';
      expect(tryParseExternalHttpUri(longUrl), isNotNull);
    });
  });

  group('launchExternalUri（url_launcher 委托）', () {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');

    /// mock url_launcher 平台通道并记录调用
    /// （与 markdown_preview_link_guard_test.dart 手法相同）。
    List<MethodCall> mockUrlLauncher(WidgetTester tester, bool canLaunch) {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return canLaunch;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      return calls;
    }

    testWidgets('canLaunch 成功时请求 1 次启动外部浏览器', (tester) async {
      final calls = mockUrlLauncher(tester, true);

      await launchExternalUri(Uri.parse('https://example.com/page'));
      await tester.pump();

      expect(calls.where((c) => c.method == 'canLaunch'), hasLength(1));
      final launches = calls.where((c) => c.method == 'launch').toList();
      expect(launches, hasLength(1));
      expect(
        (launches.single.arguments as Map)['url'],
        'https://example.com/page',
      );
    });

    testWidgets('canLaunch 为 false 时不调用 launch，直接吞掉', (tester) async {
      final calls = mockUrlLauncher(tester, false);

      await launchExternalUri(Uri.parse('https://example.com/page'));
      await tester.pump();

      expect(calls.where((c) => c.method == 'canLaunch'), hasLength(1));
      expect(calls.where((c) => c.method == 'launch'), isEmpty);
    });
  });
}
