import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/screens/file_browser/widgets/file_action_menu.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';

/// brief（R45）里的扩展名白名单（带点、原顺序）。
const _whitelist = [
  '.txt', '.log', '.json', '.yaml', '.yml', '.toml', '.xml', '.csv', //
  '.sh', '.py', '.js', '.ts', '.dart', '.c', '.h', '.cpp', '.java', '.kt', //
  '.go', '.rs', '.rb', '.php', '.html', '.css', '.ini', '.conf', '.cfg',
];

FileEntry _file(String name) =>
    FileEntry(name: name, fullPath: '/home/user/$name', isDirectory: false);

void main() {
  group('FileActionMenu.isTextFile（R45 扩展名白名单）', () {
    test('白名单里的扩展名都判为文本文件', () {
      expect(_whitelist, hasLength(27));
      for (final ext in _whitelist) {
        expect(
          FileActionMenu.isTextFile(_file('name$ext')),
          isTrue,
          reason: ext,
        );
      }
    });

    test('扩展名比较忽略大小写', () {
      for (final name in [
        'README.TXT',
        'app.Log',
        'CONFIG.JSON',
        'build.YML',
      ]) {
        expect(FileActionMenu.isTextFile(_file(name)), isTrue, reason: name);
      }
    });

    test('.md / .markdown 不属于文本预览（仍走 Markdown 预览）', () {
      expect(FileActionMenu.isTextFile(_file('readme.md')), isFalse);
      expect(FileActionMenu.isTextFile(_file('notes.markdown')), isFalse);
    });

    test('没有扩展名或不在白名单的扩展名不是文本文件', () {
      for (final name in [
        'Makefile',
        '.bashrc',
        'archive.tar.gz',
        'data.bin',
        'report.pdf',
        'image.png',
        'script.bash',
        'notes.',
      ]) {
        expect(FileActionMenu.isTextFile(_file(name)), isFalse, reason: name);
      }
    });
  });
}
