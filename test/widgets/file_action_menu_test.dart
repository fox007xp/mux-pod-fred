import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/file_browser/widgets/file_action_menu.dart';
import 'package:flutter_muxpod/services/sftp/file_entry.dart';
import 'package:flutter_test/flutter_test.dart';

/// FileActionMenu「下载」显示的 Widget 测试。
///
/// 验证对象（实现计划 §L2-2 / Phase 3 #6、Pattern Map Concern 26）:
/// - 文件: 显示下载
/// - 目录: 不显示下载
/// - 符号链接: 不显示下载（与从列表中排除/不可选择同等）
void main() {
  Future<void> pumpMenu(WidgetTester tester, FileEntry entry) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => FileActionMenu.show(context, entry),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  group('FileActionMenu download', () {
    testWidgets('文件时显示「下载」', (tester) async {
      const entry = FileEntry(
        name: 'report.pdf',
        fullPath: '/home/user/report.pdf',
        isDirectory: false,
        size: 1024,
      );
      await pumpMenu(tester, entry);

      expect(find.text('Download'), findsOneWidget);
    });

    testWidgets('目录时不显示「下载」', (tester) async {
      const entry = FileEntry(
        name: 'docs',
        fullPath: '/home/user/docs',
        isDirectory: true,
      );
      await pumpMenu(tester, entry);

      expect(find.text('Download'), findsNothing);
    });

    testWidgets('符号链接时不显示「下载」', (tester) async {
      const entry = FileEntry(
        name: 'link.txt',
        fullPath: '/home/user/link.txt',
        isDirectory: false,
        isSymlink: true,
      );
      await pumpMenu(tester, entry);

      expect(find.text('Download'), findsNothing);
    });
  });
}
