import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/download_provider.dart';
import 'package:flutter_muxpod/screens/file_browser/widgets/transfer_progress_sheet.dart';
import 'package:flutter_muxpod/widgets/file_transfer/transfer_progress_row.dart';

/// 将 displayProvider 固定为指定状态的 fake。
///
/// 弹窗 UI 测试不跑真实传输 IO。`cancel()` 由父类实现修改 phase
/// 迁移到 cancelled 状态（此时 token 尚未生成因此为 no-op）。
class _FakeDownloadNotifier extends DownloadNotifier {
  _FakeDownloadNotifier(this.initial);

  final DownloadState initial;

  @override
  DownloadState build() => initial;
}

DownloadItemState _item(
  String name, {
  int totalBytes = 300,
  int received = 0,
  bool isError = false,
  bool isSkipped = false,
  bool isCompleted = false,
  String? errorMessage,
}) {
  return DownloadItemState(
    remotePath: '/remote/$name',
    name: name,
    localPath: '/tmp/dl/$name',
    totalBytes: totalBytes,
    bytesReceived: received,
    isError: isError,
    isSkipped: isSkipped,
    isCompleted: isCompleted,
    errorMessage: errorMessage,
  );
}

Future<ProviderContainer> pumpSheet(
  WidgetTester tester,
  DownloadState state,
) async {
  final container = ProviderContainer(
    overrides: [
      downloadProvider.overrideWith(() => _FakeDownloadNotifier(state)),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showTransferProgressSheet(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('showTransferProgressSheet', () {
    testWidgets('downloading 中显示总进度、数量、速度和条目行', (tester) async {
      final state = DownloadState(
        phase: DownloadPhase.downloading,
        items: [
          _item('a.bin', received: 100),
          _item('b.bin', received: 300, isCompleted: true),
          _item('c.bin', isError: true, errorMessage: 'boom'),
          _item('d.bin', isSkipped: true),
        ],
        speedLabel: '1.5 MB/s',
      );
      final container = await pumpSheet(tester, state);

      // 全部传输条目行（使用基础组件 TransferProgressRow）
      expect(find.byType(TransferProgressRow), findsNWidgets(4));
      // 已处理数 n / 总数（completed 1 + failed 1 + skipped 1 = 3 / 4）
      expect(find.text('3 / 4'), findsOneWidget);
      // 全体速度
      expect(find.text('1.5 MB/s'), findsOneWidget);
      // 红色错误原因文字展示
      expect(find.text('boom'), findsOneWidget);
      expect(find.text('c.bin'), findsOneWidget);
      // 跳过的标记文案
      expect(find.text('d.bin（Skip）'), findsOneWidget);
      expect(container.read(downloadProvider).phase, DownloadPhase.downloading);
    });

    testWidgets('点击取消按钮后 phase=cancelled 且弹窗关闭', (tester) async {
      final state = DownloadState(
        phase: DownloadPhase.downloading,
        items: [_item('a.bin', received: 50)],
        speedLabel: '0 B/s',
      );
      final container = await pumpSheet(tester, state);

      expect(find.byType(TransferProgressRow), findsOneWidget);

      await tester.tap(find.text('Cancel transfer'));
      await tester.pumpAndSettle();

      expect(container.read(downloadProvider).phase, DownloadPhase.cancelled);
      // 弹窗会自动关闭
      expect(find.byType(TransferProgressRow), findsNothing);
    });

    testWidgets('completed 阶段弹窗会自动关闭', (tester) async {
      final state = DownloadState(
        phase: DownloadPhase.completed,
        items: [_item('a.bin', received: 300, isCompleted: true)],
      );
      await pumpSheet(tester, state);

      // pump 后立即显示，随后自动关闭（post-frame pop 之后）
      await tester.pumpAndSettle();
      expect(find.byType(TransferProgressRow), findsNothing);
    });
  });
}
