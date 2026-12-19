// 新建/编辑服务器表单：有改动时返回前先确认，没有改动直接返回。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/screens/connections/connection_form_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

/// 连接列表只保存在内存里（不写本地存储）。
class _FakeConnectionsNotifier extends ConnectionsNotifier {
  _FakeConnectionsNotifier([this._initial = const []]);

  final List<Connection> _initial;

  @override
  ConnectionsState build() => ConnectionsState(connections: _initial);

  @override
  Future<void> add(Connection connection) async {
    state = state.copyWith(connections: [...state.connections, connection]);
  }
}

/// 在宿主页面上 push 打开表单，返回表单的连接列表 notifier。
///
/// 表单放在栈顶（和实际使用一致），这样 pop 之后能观察到宿主页面。
Future<_FakeConnectionsNotifier> _openForm(
  WidgetTester tester, {
  Connection? existing,
}) async {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final notifier = _FakeConnectionsNotifier([if (existing != null) existing]);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [connectionsProvider.overrideWith(() => notifier)],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        ConnectionFormScreen(connectionId: existing?.id),
                  ),
                ),
                child: const Text('OPEN FORM'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OPEN FORM'));
  await tester.pumpAndSettle();
  expect(find.byType(ConnectionFormScreen), findsOneWidget);
  return notifier;
}

Finder _field(int index) => find.byType(TextFormField).at(index);

String _fieldText(WidgetTester tester, int index) =>
    tester.widget<TextFormField>(_field(index)).controller!.text;

/// 确认框里的文字（AppBar 上也有一个 Cancel，要限定在对话框内查找）。
Finder _inDialog(String text) {
  return find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text(text),
  );
}

/// 系统返回键 / 返回手势。
Future<void> _pressBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SecureStorageService.setTestValues(const {});
    addTearDown(() => SecureStorageService.setTestValues(null));
  });

  testWidgets('back with changes asks to discard; Cancel keeps the form', (
    tester,
  ) async {
    await _openForm(tester);

    // 只在名称栏输入：这不会触发表单重建，改动要在返回时才判断。
    await tester.enterText(_field(0), 'Production');
    await tester.pump();

    await _pressBack(tester);

    expect(find.text('Discard changes?'), findsOneWidget);

    await tester.tap(_inDialog('Cancel'));
    await tester.pumpAndSettle();

    // 留在表单，已填的内容还在。
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(ConnectionFormScreen), findsOneWidget);
    expect(_fieldText(tester, 0), 'Production');
  });

  testWidgets('back with changes and Discard exits the form', (tester) async {
    await _openForm(tester);

    await tester.enterText(_field(1), '192.168.1.1');
    await tester.pump();

    await _pressBack(tester);
    expect(find.text('Discard changes?'), findsOneWidget);

    await tester.tap(_inDialog('Discard'));
    await tester.pumpAndSettle();

    expect(find.byType(ConnectionFormScreen), findsNothing);
    expect(find.text('OPEN FORM'), findsOneWidget);
  });

  testWidgets('back without changes exits without asking', (tester) async {
    await _openForm(tester);

    await _pressBack(tester);

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(ConnectionFormScreen), findsNothing);
    expect(find.text('OPEN FORM'), findsOneWidget);
  });

  testWidgets(
    'Cancel button asks the same way and exits directly once reverted',
    (tester) async {
      await _openForm(tester);

      await tester.enterText(_field(0), 'Production');
      await tester.pump();

      // 有改动：取消按钮同样先确认。
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(_inDialog('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(ConnectionFormScreen), findsOneWidget);

      // 改回初始值：内容与初始值相同，不算改动，取消时直接退出。
      await tester.enterText(_field(0), '');
      await tester.pump();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(ConnectionFormScreen), findsNothing);
    },
  );

  testWidgets('toggling password visibility is not a change', (tester) async {
    final existing = Connection(
      id: 'c1',
      name: 'Server',
      host: 'host',
      username: 'user',
      createdAt: DateTime(2026),
    );
    await _openForm(tester, existing: existing);

    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility), findsWidgets);

    await _pressBack(tester);

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(ConnectionFormScreen), findsNothing);
  });

  testWidgets('saving exits the form without the discard dialog', (
    tester,
  ) async {
    final notifier = await _openForm(tester);

    await tester.enterText(_field(0), 'Production');
    await tester.enterText(_field(1), '192.168.1.1');
    await tester.enterText(_field(3), 'user');
    await tester.enterText(_field(6), 'secret');
    await tester.pump();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(ConnectionFormScreen), findsNothing);
    expect(notifier.state.connections, hasLength(1));
  });
}
