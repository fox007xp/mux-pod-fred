/// `HerdrCaretComposer` 测试用的 fake 与辅助函数。
///
/// 用手写 fake（[FakeHerdrCaretHost]）实现 `HerdrCaretHost`，
/// 把通过 [pumpRefFor] 获取的真实 `WidgetRef` 传给 `ref`。
library;

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/providers/ssh_provider.dart';
import 'package:flutter_muxpod/screens/terminal/herdr/herdr_caret.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_backend.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_helper_manifest.dart';
import 'package:flutter_muxpod/services/herdr/caret/herdr_caret_snapshot_reader.dart';
import 'package:flutter_muxpod/services/herdr/herdr_adapter.dart';
import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_pane_frame_reader.dart';
import 'package:flutter_muxpod/services/herdr/herdr_snapshot_cache.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_hyperlink_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_helper_manager.dart'
    show HerdrScrollbackLinkHelperRunner;
import 'package:flutter_muxpod/services/herdr/hyperlink/herdr_scrollback_link_reader.dart';
import 'package:flutter_muxpod/services/herdr/hyperlink/scrollback_link_cache.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_settings_notifier.dart';
import '../../../helpers/fake_ssh_client.dart';
import '../../../helpers/fake_ssh_notifier.dart';

/// 与 [HerdrCaretHelperManager]/[HerdrHyperlinkHelperManager] 部署校验同构的
/// 最小 manifest（不经过 `.load()` 读取打包资源，直接验证 [HerdrCaretComposer.ensureInstaller]）。
HerdrCaretHelperManifest testManifest() => HerdrCaretHelperManifest.fromJson(
  jsonEncode({
    'version': 1,
    'helperName': 'herdr-caret-helper',
    'platforms': [
      {
        'id': 'linux-x86_64',
        'os': 'linux',
        'arch': 'x86_64',
        'asset': 'assets/herdr-caret-helper/linux-x86_64/herdr-caret-helper',
        'size': 1,
        'sha256': ''.padLeft(64, '0'),
      },
    ],
  }),
);

class FakeHerdrCaretHost implements HerdrCaretHost {
  FakeHerdrCaretHost({required this.ref});

  bool isDisposedValue = false;

  HerdrStatus? caretStatusValue;

  /// 不固定为 null，允许测试注入（setupHyperlinkProduction / setupProduction
  /// 要求 snapshotCache、frameAdapter 非 null）。
  HerdrSnapshotCache? snapshotCacheValue;
  HerdrAdapter? frameAdapterValue;

  int setFrameReaderCalls = 0;

  @override
  final WidgetRef ref;

  @override
  bool get isMounted => true;

  @override
  bool get isDisposed => isDisposedValue;

  @override
  MultiplexerBackendKind get backendKind => MultiplexerBackendKind.herdr;

  @override
  HerdrAdapter? get frameAdapter => frameAdapterValue;

  /// [snapshotCache] 的读取次数。
  int snapshotCacheReads = 0;

  /// 非 null 时，在第 [swapSnapshotCacheOnRead] 次读取 [snapshotCache] 时
  /// 替换为该 cache（后续读取也返回替换后的实例）。模拟 await 过程中
  /// 发生重连（cache 实例被替换）的场景。
  HerdrSnapshotCache? swapSnapshotCacheTo;
  int swapSnapshotCacheOnRead = 0;

  @override
  HerdrSnapshotCache? get snapshotCache {
    snapshotCacheReads++;
    if (swapSnapshotCacheTo != null &&
        snapshotCacheReads == swapSnapshotCacheOnRead) {
      snapshotCacheValue = swapSnapshotCacheTo;
    }
    return snapshotCacheValue;
  }

  @override
  HerdrCaretSnapshotReader? get injectedReader => null;

  @override
  HerdrHyperlinkReader? get injectedHyperlinkReader => null;

  @override
  HerdrCaretSnapshotReader? caretReader;

  @override
  HerdrStatus? get caretStatus => caretStatusValue;

  @override
  set caretStatus(HerdrStatus? value) => caretStatusValue = value;

  @override
  HerdrHyperlinkReader? hyperlinkReader;

  @override
  void setFrameReader(HerdrPaneFrameReader reader) => setFrameReaderCalls++;

  @override
  void clearViewCaret() {}

  // ---- 滚动模式链接读取相关 ----
  String? currentPaneIdValue;

  @override
  String? get currentPaneId => currentPaneIdValue;

  @override
  ScrollbackLinkCache? scrollbackLinkCache;

  @override
  HerdrScrollbackLinkReader? scrollbackLinkReader;

  HerdrScrollbackLinkHelperRunner? injectedScrollbackLinkHelperRunnerValue;

  @override
  HerdrScrollbackLinkHelperRunner? get injectedScrollbackLinkHelperRunner =>
      injectedScrollbackLinkHelperRunnerValue;

  List<String> bodyLinesForValue = const [];

  @override
  List<String> Function() get bodyLinesFor =>
      () => bodyLinesForValue;

  bool isActiveValue = true;

  @override
  bool Function() get isActive =>
      () => isActiveValue;

  bool isSelectModeActiveValue = true;

  @override
  bool Function() get isSelectModeActive =>
      () => isSelectModeActiveValue;

  int notifyScrollbackLinksUpdatedCalls = 0;

  @override
  void Function() get notifyScrollbackLinksUpdated =>
      () => notifyScrollbackLinksUpdatedCalls++;

  ({Object? identity, int generation})? currentSnapshotIdentityValue;

  @override
  ({Object? identity, int generation})? Function()
  get currentSnapshotIdentity =>
      () => currentSnapshotIdentityValue;

  @override
  DateTime Function()? scrollbackLinkClock;
}

/// pump 一个用 [client] 覆盖 [sshProvider] 的最小组件并返回从中取得的
/// 真实 [WidgetRef]（供 [FakeHerdrCaretHost.ref] 使用）。
///
/// 若 [settings] 非 null，同时覆盖 [settingsProvider]（供判断 `experimentalHerdrHyperlinksEnabled`）。
Future<WidgetRef> pumpRefFor(
  WidgetTester tester,
  FakeSshClient client, {
  AppSettings? settings,
}) async {
  late WidgetRef captured;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sshProvider.overrideWith(() => FakeSshNotifier(client: client)),
        if (settings != null)
          settingsProvider.overrideWith(
            () => FakeSettingsNotifier(settings: settings),
          ),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return captured;
}
