import 'package:flutter_muxpod/services/herdr/herdr_models.dart';
import 'package:flutter_muxpod/services/herdr/herdr_target_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

/// 2 workspace × 2 tab × 2 pane 的 snapshot。
///
/// - w1 (label "lab-ws1"): tab w1:t1 (pane w1:p1 focused / w1:p2), tab w1:t2 (w1:p3 / w1:p4)
/// - w2 (label "lab-ws2"): tab w2:t1 (w2:p1 / w2:p2 focused)
/// - 全局焦点: w2:p2（focusedPaneId）
HerdrSnapshot _multiWorkspaceSnapshot() {
  return HerdrSnapshot(
    protocol: 17,
    version: '0.7.5',
    focusedWorkspaceId: 'w2',
    focusedTabId: 'w2:t1',
    focusedPaneId: 'w2:p2',
    workspaces: const [
      HerdrWorkspace(
        id: 'w1',
        label: 'lab-ws1',
        number: 1,
        focused: false,
        activeTabId: 'w1:t1',
      ),
      HerdrWorkspace(
        id: 'w2',
        label: 'lab-ws2',
        number: 2,
        focused: true,
        activeTabId: 'w2:t1',
      ),
    ],
    tabs: const [
      HerdrTab(
        id: 'w1:t1',
        workspaceId: 'w1',
        label: '1',
        number: 1,
        focused: true,
      ),
      HerdrTab(
        id: 'w1:t2',
        workspaceId: 'w1',
        label: '2',
        number: 2,
        focused: false,
      ),
      HerdrTab(
        id: 'w2:t1',
        workspaceId: 'w2',
        label: '1',
        number: 1,
        focused: true,
      ),
    ],
    panes: const [
      HerdrPane(
        id: 'w1:p1',
        workspaceId: 'w1',
        tabId: 'w1:t1',
        focused: true,
        cwd: '/tmp',
      ),
      HerdrPane(id: 'w1:p2', workspaceId: 'w1', tabId: 'w1:t1', focused: false),
      HerdrPane(id: 'w1:p3', workspaceId: 'w1', tabId: 'w1:t2', focused: false),
      HerdrPane(id: 'w1:p4', workspaceId: 'w1', tabId: 'w1:t2', focused: false),
      HerdrPane(id: 'w2:p1', workspaceId: 'w2', tabId: 'w2:t1', focused: false),
      HerdrPane(id: 'w2:p2', workspaceId: 'w2', tabId: 'w2:t1', focused: true),
    ],
  );
}

void main() {
  final snapshot = _multiWorkspaceSnapshot();

  group('HerdrTargetResolver.resolve 直接指定 pane', () {
    test('返回 paneIds 中第一个存在的 pane', () {
      expect(
        HerdrTargetResolver.resolve(snapshot, paneIds: ['w1:p1']),
        'w1:p1',
      );
    });

    test('paneIds 不存在时尝试下一个（initial → last 优先顺序）', () {
      expect(
        HerdrTargetResolver.resolve(snapshot, paneIds: ['gone:p1', 'w2:p2']),
        'w2:p2',
      );
    });

    test('paneIds 全部不存在时回退到 workspace 解析', () {
      expect(
        HerdrTargetResolver.resolve(
          snapshot,
          paneIds: ['gone:p1'],
          workspaceLabel: 'lab-ws2',
        ),
        'w2:p2', // w2 的焦点 pane
      );
    });
  });

  group('HerdrTargetResolver.resolve workspace 解析', () {
    test('workspaceLabel 的 label 一致 → 焦点 pane', () {
      expect(
        HerdrTargetResolver.resolve(snapshot, workspaceLabel: 'lab-ws1'),
        'w1:p1',
      );
    });

    test('workspaceLabel 也会回退到 id 一致', () {
      expect(
        HerdrTargetResolver.resolve(snapshot, workspaceLabel: 'w2'),
        'w2:p2',
      );
    });

    test('指定 workspaceId 时选择一致的 workspace', () {
      expect(HerdrTargetResolver.resolve(snapshot, workspaceId: 'w1'), 'w1:p1');
      expect(HerdrTargetResolver.resolve(snapshot, workspaceId: 'w2'), 'w2:p2');
    });

    test('未指定 workspace 时取首个 workspace 的焦点 pane', () {
      expect(HerdrTargetResolver.resolve(snapshot), 'w1:p1');
    });

    test('workspace 内没有焦点 pane 时取首个 pane', () {
      final noFocused = HerdrSnapshot(
        focusedPaneId: null,
        workspaces: const [
          HerdrWorkspace(id: 'w1', label: 'lab-ws1', number: 1),
        ],
        tabs: const [
          HerdrTab(id: 'w1:t1', workspaceId: 'w1', label: '1', number: 1),
        ],
        panes: const [
          HerdrPane(id: 'w1:p1', workspaceId: 'w1', tabId: 'w1:t1'),
          HerdrPane(id: 'w1:p2', workspaceId: 'w1', tabId: 'w1:t1'),
        ],
      );
      expect(HerdrTargetResolver.resolve(noFocused), 'w1:p1');
    });
  });

  group('HerdrTargetResolver.resolve 指定 tab', () {
    test('指定 tabId 时返回该 tab 内的焦点 pane', () {
      expect(
        HerdrTargetResolver.resolve(snapshot, tabId: 'w1:t2'),
        'w1:p3', // tab 内没有焦点 pane，取首个
      );
    });

    test('指定 tabId 且有焦点 pane 时返回它', () {
      expect(HerdrTargetResolver.resolve(snapshot, tabId: 'w1:t1'), 'w1:p1');
    });

    test('workspaceId + tabId + paneId 的组合', () {
      expect(
        HerdrTargetResolver.resolve(
          snapshot,
          workspaceId: 'w1',
          tabId: 'w1:t2',
          paneIds: ['w1:p4'],
        ),
        'w1:p4',
      );
    });

    test('tabId 不在 workspace 中时回退到 workspace 内', () {
      expect(
        HerdrTargetResolver.resolve(
          snapshot,
          workspaceId: 'w1',
          tabId: 'w1:no_such',
        ),
        'w1:p1', // workspace 整体的焦点 pane
      );
    });
  });

  group('HerdrTargetResolver.resolve 全局回退与空', () {
    test('workspace 内没有 pane 时回退到 focusedPaneId', () {
      final emptyWorkspace = HerdrSnapshot(
        focusedPaneId: 'w2:p2',
        workspaces: const [
          HerdrWorkspace(id: 'w1', label: 'lab-ws1', number: 1),
        ],
        tabs: const <HerdrTab>[],
        panes: const [
          HerdrPane(id: 'w2:p2', workspaceId: 'w2', tabId: 'w2:t1'),
        ],
      );
      expect(HerdrTargetResolver.resolve(emptyWorkspace), 'w2:p2');
    });

    test('focusedPaneId 不在 panes 中时忽略并取首个 pane', () {
      final staleFocus = HerdrSnapshot(
        focusedPaneId: 'gone:p9',
        workspaces: const [
          HerdrWorkspace(id: 'w1', label: 'lab-ws1', number: 1),
        ],
        tabs: const [
          HerdrTab(id: 'w1:t1', workspaceId: 'w1', label: '1', number: 1),
        ],
        panes: const [
          HerdrPane(id: 'w1:p1', workspaceId: 'w1', tabId: 'w1:t1'),
        ],
      );
      expect(HerdrTargetResolver.resolve(staleFocus), 'w1:p1');
    });

    test('workspace 为空时返回 null', () {
      expect(HerdrTargetResolver.resolve(const HerdrSnapshot()), isNull);
    });

    test('pane 为空时返回 null', () {
      final noPanes = HerdrSnapshot(
        workspaces: const [
          HerdrWorkspace(id: 'w1', label: 'lab-ws1', number: 1),
        ],
        tabs: const [
          HerdrTab(id: 'w1:t1', workspaceId: 'w1', label: '1', number: 1),
        ],
        panes: const <HerdrPane>[],
      );
      expect(HerdrTargetResolver.resolve(noPanes), isNull);
    });
  });
}
