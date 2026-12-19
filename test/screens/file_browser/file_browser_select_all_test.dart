import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/file_browser_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/file_browser_screen.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';

import '../../helpers/fake_file_browser_notifier.dart';
import '../../helpers/fake_settings_notifier.dart';
import '../../helpers/fake_ssh_client.dart';
import '../../helpers/fake_ssh_notifier.dart';

/// 显示条目可以事后替换的 [FileBrowserNotifier] fake。
///
/// 用于验证多选模式下列表发生变化（可选文件消失）的场景。
class _MutableFileBrowserNotifier extends FileBrowserNotifier {
  _MutableFileBrowserNotifier(this._entries);

  List<FileEntry> _entries;

  void replaceEntries(List<FileEntry> next) {
    _entries = next;
    state = FileBrowserState(entries: next);
  }

  @override
  FileBrowserState build() => FileBrowserState(entries: _entries);

  @override
  Future<void> initialize(String? paneId) async {}

  @override
  Future<void> navigateToDirectory(String path) async {}
}

FileEntry _file(String name) => FileEntry(
  name: name,
  fullPath: '/home/user/$name',
  isDirectory: false,
  size: 300,
);

FileEntry _dir(String name) =>
    FileEntry(name: name, fullPath: '/home/user/$name', isDirectory: true);

FileEntry _symlink(String name) => FileEntry(
  name: name,
  fullPath: '/home/user/$name',
  isDirectory: false,
  isSymlink: true,
  size: 300,
);

Future<ProviderContainer> _pumpScreen(
  WidgetTester tester, {
  List<FileEntry>? entries,
  FileBrowserNotifier? notifier,
}) async {
  final container = ProviderContainer(
    overrides: [
      fileBrowserProvider.overrideWith(
        () => notifier ?? FakeFileBrowserNotifier(entries: entries!),
      ),
      sshProvider.overrideWith(() => FakeSshNotifier(client: FakeSshClient())),
      settingsProvider.overrideWith(
        () => FakeSettingsNotifier(settings: const AppSettings()),
      ),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const FileBrowserScreen(connectionId: 'test-conn'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

/// 按列表顺序返回多选模式下的复选框取值（只有可选文件有复选框）。
List<bool?> _checkboxValues(WidgetTester tester) => tester
    .widgetList<Checkbox>(find.byType(Checkbox))
    .map((c) => c.value)
    .toList();

/// 长按进入多选模式（此时 [name] 处于选中状态）。
Future<void> _enterSelectMode(WidgetTester tester, String name) async {
  await tester.longPress(find.text(name));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('多选模式的全选（R44）', () {
    testWidgets('全选会选中当前目录下全部可选文件（目录、符号链接除外）', (tester) async {
      await _pumpScreen(
        tester,
        entries: [
          _dir('docs'),
          _file('a.txt'),
          _file('b.log'),
          _symlink('lnk'),
        ],
      );
      await _enterSelectMode(tester, 'a.txt');
      expect(find.text('1 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();

      // 目录和符号链接不可选，所以只有 2 个可选文件被选中。
      expect(find.text('2 selected'), findsOneWidget);
      expect(_checkboxValues(tester), [true, true]);
    });

    testWidgets('部分选中时点全选会补齐其余可选文件', (tester) async {
      await _pumpScreen(
        tester,
        entries: [_file('a.txt'), _file('b.txt'), _file('c.txt')],
      );
      await _enterSelectMode(tester, 'b.txt');

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();

      expect(find.text('3 selected'), findsOneWidget);
      expect(_checkboxValues(tester), [true, true, true]);
    });

    testWidgets('全部已选中时 tooltip 变为 Deselect all，再点一次清空选中但仍留在多选模式', (
      tester,
    ) async {
      await _pumpScreen(tester, entries: [_file('a.txt'), _file('b.txt')]);
      await _enterSelectMode(tester, 'a.txt');

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();

      // 全部选中后按钮切换为“取消全选”。
      expect(find.byTooltip('Deselect all'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsNothing);

      await tester.tap(find.byTooltip('Deselect all'));
      await tester.pumpAndSettle();

      // 选中清空，但多选模式保持（取消全选不等于退出多选）。
      expect(find.text('0 selected'), findsOneWidget);
      expect(_checkboxValues(tester), [false, false]);
      expect(find.byTooltip('Select all'), findsOneWidget);
      expect(find.byTooltip('Clear selection'), findsOneWidget);
      expect(find.byTooltip('Sort'), findsNothing);
    });

    testWidgets('手动逐个勾选到全部选中时 tooltip 变为 Deselect all', (tester) async {
      await _pumpScreen(tester, entries: [_file('a.txt'), _file('b.txt')]);
      await _enterSelectMode(tester, 'a.txt');
      expect(find.byTooltip('Select all'), findsOneWidget);

      // 不点全选，手动勾上最后一个可选文件。
      await tester.tap(find.text('b.txt'));
      await tester.pumpAndSettle();

      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byTooltip('Deselect all'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsNothing);
    });

    testWidgets('全选后取消其中一项时 tooltip 变回 Select all', (tester) async {
      await _pumpScreen(tester, entries: [_file('a.txt'), _file('b.txt')]);
      await _enterSelectMode(tester, 'a.txt');

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Deselect all'), findsOneWidget);

      // 取消一项后不再是全部选中，按钮回到“全选”。
      await tester.tap(find.text('b.txt'));
      await tester.pumpAndSettle();

      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsOneWidget);
      expect(find.byTooltip('Deselect all'), findsNothing);
    });

    testWidgets('没有可选文件时全选不做任何事', (tester) async {
      final notifier = _MutableFileBrowserNotifier([_file('a.txt')]);
      await _pumpScreen(tester, notifier: notifier);
      await _enterSelectMode(tester, 'a.txt');

      // 多选模式下列表变成只剩不可选条目（相当于重新读取目录）。
      notifier.replaceEntries([_dir('docs')]);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();

      // 选中状态、多选模式、按钮显示都不变。
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsOneWidget);
      expect(find.byTooltip('Clear selection'), findsOneWidget);
    });

    testWidgets('非多选模式不显示全选按钮', (tester) async {
      await _pumpScreen(tester, entries: [_file('a.txt')]);

      expect(find.byTooltip('Select all'), findsNothing);
      expect(find.byTooltip('Deselect all'), findsNothing);
    });
  });
}
