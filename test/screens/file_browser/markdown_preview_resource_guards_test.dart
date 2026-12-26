import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/file_browser/widgets/sftp_markdown_image.dart';
import 'helpers/markdown_preview_pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('MarkdownPreviewScreen - 图片加载守卫（结构验证、L-3）', () {
    const mdImages = '''
# Images

![relative](./img.png)
![traversal](../secret.png)
![root](/etc/passwd.png)
![https](https://example.com/logo.png)
![private](http://192.168.1.10/x.png)
![loopback](http://127.0.0.1:8080/x.png)
![data](data:image/png;base64,iVBORw0KGgo=)
![ftp](ftp://example.com/x.png)
''';

    testWidgets('相对路径走 SFTP 解析，拒绝名单用占位图，仅 https 走网络（仅允许时拉取）', (tester) async {
      final sftpClient = RecordingSftpClient(
        contentsByPath: {
          '/home/user/docs/readme.md': bytes(mdImages),
          '/home/user/docs/img.png': kTinyPng,
        },
      );
      await pumpScreen(tester, sftpClient: sftpClient);

      // --- SFTP 读取仅限 md 本体 + 允许的相对路径 1 个
      //（拒绝名单中的地址一律不 open）---
      expect(sftpClient.openedPaths, [
        '/home/user/docs/readme.md',
        '/home/user/docs/img.png',
      ], reason: '路径穿越、根路径、绝对 URL 均不调用 SFTP');
      // 相对路径成功 → Image.memory（按 ImageProvider 结构验证）
      final memoryImages = tester
          .widgetList<Image>(
            find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage),
          )
          .toList();
      expect(memoryImages, hasLength(1));

      // --- 仅 https 允许走网络（localhost / 私有 IP 拒绝）---
      // 结构验证：imageBuilder 返回 Image.network（NetworkImage）本身
      // 即代表「仅允许时 GET」（测试环境中 HTTP 失败会构建 errorBuilder，
      // 但 Image widget 仍留在树中，因此可按 NetworkImage 判定）。
      final networkImages = tester
          .widgetList<Image>(
            find.byWidgetPredicate(
              (w) => w is Image && w.image is NetworkImage,
            ),
          )
          .toList();
      expect(networkImages, hasLength(1), reason: '仅允许 https://example.com');
      expect(
        (networkImages.single.image as NetworkImage).url,
        'https://example.com/logo.png',
      );

      // --- 拒否群（traversal / root / private / loopback / data / ftp）---
      expect(find.byIcon(Icons.broken_image), findsNWidgets(6));
    });
  });

  group('SftpMarkdownImage.resolveImage（纯函数、结构验证）', () {
    test('相对路径以 .md 所在目录为基准经 SFTP 解析', () {
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('./img.png'),
        mdBaseDirectory: '/home/user/docs',
      );
      expect(r.kind, MarkdownImageResolvedKind.sftp);
      expect(r.sftpPath, '/home/user/docs/img.png');
    });

    test('子目录相对路径在基准目录内则允许', () {
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('assets/img.png'),
        mdBaseDirectory: '/home/user/docs',
      );
      expect(r.kind, MarkdownImageResolvedKind.sftp);
      expect(r.sftpPath, '/home/user/docs/assets/img.png');
    });

    test('通过 `../` 逃出基准目录外的相对路径被拒绝（路径穿越）', () {
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('../secret.png'),
        mdBaseDirectory: '/home/user/docs',
      );
      expect(r.kind, MarkdownImageResolvedKind.denied);
    });

    test('根相对路径（以 / 开头）不在基准目录内故被拒绝（D-3）', () {
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('/etc/passwd.png'),
        mdBaseDirectory: '/home/user/docs',
      );
      expect(r.kind, MarkdownImageResolvedKind.denied);
    });

    test('基准为服务器根目录（/）时，相对图片按根目录下路径允许（MEDIUM-2）', () {
      // .md 位于根目录直属（/README.md）：基准目录 = '/'
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('img.png'),
        mdBaseDirectory: '/',
      );
      expect(r.kind, MarkdownImageResolvedKind.sftp);
      expect(r.sftpPath, '/img.png');
      // 子目录引用也按根目录下路径允许
      final sub = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('assets/logo.png'),
        mdBaseDirectory: '/',
      );
      expect(sub.kind, MarkdownImageResolvedKind.sftp);
      expect(sub.sftpPath, '/assets/logo.png');
    });

    test('基准目录未知的相对路径被拒绝', () {
      final r = SftpMarkdownImage.resolveImage(
        uri: Uri.parse('img.png'),
        mdBaseDirectory: null,
      );
      expect(r.kind, MarkdownImageResolvedKind.denied);
    });

    test('https/http 允许（域名、公网 IP）', () {
      for (final src in [
        'https://example.com/logo.png',
        'http://example.com/x.png',
        'https://8.8.8.8/x.png',
      ]) {
        final r = SftpMarkdownImage.resolveImage(
          uri: Uri.parse(src),
          mdBaseDirectory: '/home/user/docs',
        );
        expect(r.kind, MarkdownImageResolvedKind.network, reason: src);
      }
    });

    test('即使是 https/http，localhost / 私有 IP 也拒绝', () {
      for (final src in [
        'http://localhost/x.png',
        'http://127.0.0.1/x.png',
        'http://10.1.2.3/x.png',
        'http://172.16.0.1/x.png',
        'http://172.31.255.254/x.png',
        'http://192.168.0.1/x.png',
        // IPv4-mapped IPv6 会作为 IPv6 类型直接通过，因此需显式拒绝（MEDIUM-1）
        'http://[::ffff:10.0.0.1]/x.png',
        'http://[::ffff:127.0.0.1]:8080/x.png',
        'http://[::ffff:192.168.1.1]/x.png',
      ]) {
        final r = SftpMarkdownImage.resolveImage(
          uri: Uri.parse(src),
          mdBaseDirectory: '/home/user/docs',
        );
        expect(r.kind, MarkdownImageResolvedKind.denied, reason: src);
      }
    });

    test('data URI 及其它 scheme 拒绝（本期范围外）', () {
      for (final src in [
        'data:image/png;base64,iVBORw0KGgo=',
        'ftp://example.com/x.png',
        'file:///etc/passwd',
        'mailto:a@b.c',
        'javascript:alert(1)',
      ]) {
        final r = SftpMarkdownImage.resolveImage(
          uri: Uri.parse(src),
          mdBaseDirectory: '/home/user/docs',
        );
        expect(r.kind, MarkdownImageResolvedKind.denied, reason: src);
      }
    });
  });

  group('SftpMarkdownImage.isBlockedHost（纯函数）', () {
    test('拦截 localhost、回环地址、私有 IP、unspecified 地址', () {
      for (final host in [
        'localhost',
        'LOCALHOST',
        '127.0.0.1',
        '127.8.9.10',
        '::1',
        '0.0.0.0',
        '10.0.0.1',
        '172.16.0.1',
        '172.31.255.254',
        '192.168.1.1',
        '::',
        'fc00::1',
        // IPv4-mapped IPv6（属于 IPv6 类型，isLoopback/isLinkLocal 不生效，
        // 因此需要显式再判定、MEDIUM-1）
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '::ffff:172.16.0.1',
        '::ffff:192.168.1.1',
        '::ffff:169.254.1.1',
        '::ffff:0.0.0.0',
      ]) {
        expect(SftpMarkdownImage.isBlockedHost(host), isTrue, reason: host);
      }
    });

    test('公网 IP 与域名允许', () {
      for (final host in [
        '8.8.8.8',
        '1.1.1.1',
        'example.com',
        's3.amazonaws.com',
        '172.15.0.1', // 不在 172.16/12 范围内
        '172.32.0.1',
        '::ffff:8.8.8.8', // 即使是 IPv4-mapped，公网 IPv4 仍允许
        '2001:db8::1',
      ]) {
        expect(SftpMarkdownImage.isBlockedHost(host), isFalse, reason: host);
      }
    });
  });
}
