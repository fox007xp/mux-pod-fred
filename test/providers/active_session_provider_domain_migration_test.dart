// P5: ActiveSessionProvider 测试（拆分与职责: updateSessionsFromDomain 的同名 ID 分离、legacy 迁移、歧义不迁移、不匹配丢弃）。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_muxpod/providers/active_session_provider.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_backend.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ActiveSessionProvider', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'updateSessionsFromDomain registers domain sessions with backend and preserves history',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(activeSessionsProvider.notifier);
        notifier.addOrUpdateSession(
          connectionId: 'c1',
          connectionName: 'A',
          host: 'a',
          sessionName: 'main',
          windowCount: 1,
          lastWindowIndex: 2,
          lastPaneId: '%9',
        );
        final before = container.read(activeSessionsProvider).sessions.single;

        notifier.updateSessionsFromDomain(
          connectionId: 'c1',
          connectionName: 'Renamed',
          host: 'new-host',
          sessions: const [
            MultiplexerSession(name: 'main', windowCount: 3, attached: false),
            MultiplexerSession(
              name: 'herdr-ws',
              windowCount: 5,
              attached: true,
            ),
          ],
          backend: MultiplexerBackendKind.herdr,
        );

        final sessions = container.read(activeSessionsProvider).sessions;
        expect(sessions, hasLength(2));

        final main = sessions.singleWhere((s) => s.sessionName == 'main');
        expect(main.connectionName, 'Renamed');
        expect(main.host, 'new-host');
        expect(main.windowCount, 3);
        expect(main.isAttached, isFalse);
        expect(main.backend, MultiplexerBackendKind.herdr);
        expect(main.connectedAt, before.connectedAt);
        expect(main.lastWindowIndex, 2);
        expect(main.lastPaneId, '%9');

        final ws = sessions.singleWhere((s) => s.sessionName == 'herdr-ws');
        expect(ws.windowCount, 5);
        expect(ws.isAttached, isTrue);
        expect(ws.backend, MultiplexerBackendKind.herdr);
      },
    );

    test('updateSessionsFromDomain preserves other connections', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(activeSessionsProvider.notifier);
      notifier.addOrUpdateSession(
        connectionId: 'c2',
        connectionName: 'B',
        host: 'b',
        sessionName: 'other',
        windowCount: 4,
      );

      notifier.updateSessionsFromDomain(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessions: const [MultiplexerSession(name: 'main', windowCount: 1)],
        backend: MultiplexerBackendKind.herdr,
      );

      final sessions = container.read(activeSessionsProvider).sessions;
      expect(sessions.map((s) => s.connectionId), ['c2', 'c1']);
      expect(sessions.last.backend, MultiplexerBackendKind.herdr);
    });

    test('updateSessionsFromDomain keeps same-label sessions separated by id '
        'and never cross-inherits history', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(activeSessionsProvider.notifier);

      // 上次注册: 同名标签 "tmp" 的 w3 / w4（仅 w3 有历史）
      notifier.updateSessionsFromDomain(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessions: const [
          MultiplexerSession(
            name: 'tmp',
            id: 'w3',
            windowCount: 1,
            attached: true,
          ),
          MultiplexerSession(name: 'tmp', id: 'w4', windowCount: 2),
        ],
        backend: MultiplexerBackendKind.herdr,
      );
      notifier.addOrUpdateSession(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessionName: 'tmp',
        sessionId: 'w3',
        windowCount: 1,
        lastWindowIndex: 5,
        lastPaneId: '%5',
      );
      final before = container.read(activeSessionsProvider).sessions;

      // 重新获取: 即使再次收到相同的 2 个工作区，w4 也不会横向继承 w3 的历史
      notifier.updateSessionsFromDomain(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessions: const [
          MultiplexerSession(
            name: 'tmp',
            id: 'w3',
            windowCount: 3,
            attached: true,
          ),
          MultiplexerSession(name: 'tmp', id: 'w4', windowCount: 4),
        ],
        backend: MultiplexerBackendKind.herdr,
      );

      final sessions = container.read(activeSessionsProvider).sessions;
      expect(sessions.map((s) => s.key), ['c1:w3', 'c1:w4']);

      final w3 = sessions.singleWhere((s) => s.sessionId == 'w3');
      final w4 = sessions.singleWhere((s) => s.sessionId == 'w4');
      // w3: 保留自身会话的历史
      expect(w3.windowCount, 3);
      expect(w3.connectedAt, before.first.connectedAt);
      expect(w3.lastWindowIndex, 5);
      expect(w3.lastPaneId, '%5');
      // w4: 同名但不横向继承 w3 的历史
      expect(w4.windowCount, 4);
      expect(w4.lastWindowIndex, isNull);
      expect(w4.lastPaneId, isNull);
    });

    test('updateSessionsFromDomain migrates legacy sessionId-null entry to the '
        'id key preserving history (herdr tmp w3/w4 pattern)', () async {
      // 旧数据（引入 sessionId 之前）: herdr workspace "tmp"
      // 以 sessionId: null 保存（Dashboard 上以 c1:tmp
      // 显示与点击）。
      final legacy = ActiveSession(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessionName: 'tmp',
        windowCount: 1,
        connectedAt: DateTime(2025, 1, 1, 9, 0, 0),
        lastAccessedAt: DateTime(2025, 1, 5, 18, 30, 0),
        lastWindowIndex: 3,
        lastPaneId: '%3',
      );
      SharedPreferences.setMockInitialValues({
        'active_sessions': '[${jsonEncode(legacy.toJson())}]',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(activeSessionsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(activeSessionsProvider).sessions.single.key,
        'c1:tmp',
      );

      // 连接/主页刷新后新数据（带 sessionId）到达。
      final notifier = container.read(activeSessionsProvider.notifier);
      notifier.updateSessionsFromDomain(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessions: const [
          MultiplexerSession(
            name: 'tmp',
            id: 'w3',
            windowCount: 2,
            attached: true,
          ),
          MultiplexerSession(name: 'tmp', id: 'w4', windowCount: 1),
        ],
        backend: MultiplexerBackendKind.herdr,
      );

      final sessions = container.read(activeSessionsProvider).sessions;
      // 旧 c1:tmp 消失，变成以 ID 为键的 2 条记录（Dashboard 上
      // 同名 tmp 2 条与键冲突得到解决）。
      expect(sessions.map((s) => s.key), ['c1:w3', 'c1:w4']);

      final w3 = sessions.singleWhere((s) => s.sessionId == 'w3');
      // 旧条目（sessionId: null）的历史由 w3 继承。
      expect(w3.sessionName, 'tmp');
      expect(w3.connectedAt, legacy.connectedAt);
      expect(w3.lastAccessedAt, legacy.lastAccessedAt);
      expect(w3.lastWindowIndex, 3);
      expect(w3.lastPaneId, '%3');
      expect(w3.backend, MultiplexerBackendKind.herdr);
      expect(w3.windowCount, 2);

      // w4: 同名但属于另一个工作区，因此不继承历史。
      final w4 = sessions.singleWhere((s) => s.sessionId == 'w4');
      expect(w4.connectedAt.isAfter(legacy.connectedAt), isTrue);
      expect(w4.lastWindowIndex, isNull);
      expect(w4.lastPaneId, isNull);

      // 持久化: 存储层同样以 ID 为键并带 sessionId 保存。
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final prefs = await SharedPreferences.getInstance();
      final persisted =
          jsonDecode(prefs.getString('active_sessions')!) as List<dynamic>;
      final records = persisted.cast<Map<String, dynamic>>();
      expect(records, hasLength(2));
      expect(records.map((s) => s['sessionId']), ['w3', 'w4']);
      final w3Json = records.singleWhere((s) => s['sessionId'] == 'w3');
      expect(w3Json['connectedAt'], legacy.connectedAt.toIso8601String());
      expect(
        w3Json['lastAccessedAt'],
        legacy.lastAccessedAt!.toIso8601String(),
      );
      expect(w3Json['backend'], 'herdr');
    });

    test('updateSessionsFromDomain does not migrate when multiple legacy entries '
        'share the same label (ambiguous correspondence)', () async {
      // 旧数据: 同名 "tmp" 有 2 条 sessionId: null 记录（对应 w3/w4）。
      // 两者都以 c1:tmp 为键发生冲突，无法唯一确定对应关系。
      final legacyW3 = ActiveSession(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessionName: 'tmp',
        windowCount: 1,
        connectedAt: DateTime(2025, 1, 1),
        lastAccessedAt: DateTime(2025, 1, 2),
      );
      final legacyW4 = ActiveSession(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessionName: 'tmp',
        windowCount: 1,
        connectedAt: DateTime(2025, 1, 3),
        lastAccessedAt: DateTime(2025, 1, 4),
      );
      SharedPreferences.setMockInitialValues({
        'active_sessions':
            '[${jsonEncode(legacyW3.toJson())},${jsonEncode(legacyW4.toJson())}]',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(activeSessionsProvider);
      await Future<void>.delayed(Duration.zero);
      final loaded = container.read(activeSessionsProvider).sessions;
      expect(loaded, hasLength(2));
      expect(loaded.map((s) => s.key), ['c1:tmp', 'c1:tmp']);

      final notifier = container.read(activeSessionsProvider.notifier);
      notifier.updateSessionsFromDomain(
        connectionId: 'c1',
        connectionName: 'A',
        host: 'a',
        sessions: const [
          MultiplexerSession(name: 'tmp', id: 'w3', windowCount: 2),
          MultiplexerSession(name: 'tmp', id: 'w4', windowCount: 2),
        ],
        backend: MultiplexerBackendKind.herdr,
      );

      // 旧条目被丢弃，替换为以 ID 为键的 2 条记录。
      // 因存在歧义不继承历史（connectedAt 为新时间）。
      final sessions = container.read(activeSessionsProvider).sessions;
      expect(sessions.map((s) => s.key), ['c1:w3', 'c1:w4']);
      for (final s in sessions) {
        expect(s.connectedAt.isAfter(legacyW4.connectedAt), isTrue);
        expect(s.lastWindowIndex, isNull);
        expect(s.lastPaneId, isNull);
      }
    });

    test(
      'updateSessionsFromDomain drops legacy entries whose label has no match '
      'in the new data',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final notifier = container.read(activeSessionsProvider.notifier);
        // 旧条目（sessionId: null）
        notifier.addOrUpdateSession(
          connectionId: 'c1',
          connectionName: 'A',
          host: 'a',
          sessionName: 'old-session',
          windowCount: 1,
          lastWindowIndex: 2,
          lastPaneId: '%2',
        );

        // 新数据中没有 "old-session"（工作区已消失）
        notifier.updateSessionsFromDomain(
          connectionId: 'c1',
          connectionName: 'A',
          host: 'a',
          sessions: const [
            MultiplexerSession(name: 'main', id: r'$0', windowCount: 3),
          ],
        );

        final sessions = container.read(activeSessionsProvider).sessions;
        expect(sessions.map((s) => s.key), [r'c1:$0']);
        expect(sessions.single.sessionName, 'main');
        expect(sessions.single.sessionId, r'$0');
      },
    );
  });
}
