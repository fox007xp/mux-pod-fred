// 默认 ^C 自定义键：新装即带、已有布局一次性补上、删除后不再出现。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_muxpod/providers/custom_keys_provider.dart';
import 'package:flutter_muxpod/services/custom_keys/custom_key_button.dart';

Future<CustomKeysState> loadState(ProviderContainer container) async {
  container.read(customKeysProvider); // 触发 build + 异步 _load
  await pumpEventQueue();
  return container.read(customKeysProvider);
}

String tokenOf(CustomKeyButton button) => 'ck:${button.id.substring(3)}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fresh install ships ^C in the custom row', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    final button = s.buttons.singleWhere(
      (b) => b.id == CustomKeysNotifier.defaultInterruptButtonId,
    );
    expect(button.label, '^C');
    expect(button.steps, [
      const CustomKeyStep(type: CustomKeyStepType.key, value: 'C-c'),
    ]);
    expect(s.rows.first, [tokenOf(button)]);
  });

  test('existing layout gets ^C once, appended to the first row', () async {
    final existing = {
      'id': 'ck_1_a',
      'label': 'X',
      'steps': [
        {'type': 'text', 'value': 'x'},
      ],
    };
    SharedPreferences.setMockInitialValues({
      CustomKeysNotifier.buttonsKey: jsonEncode([existing]),
      CustomKeysNotifier.rowsKey: jsonEncode([
        ['ck:1_a'],
        CustomKeyRows.standardRow1,
        CustomKeyRows.standardRow2,
      ]),
      CustomKeysNotifier.bspaceMigrationKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    expect(s.buttons.map((b) => b.id), [
      'ck_1_a',
      CustomKeysNotifier.defaultInterruptButtonId,
    ]);
    expect(s.rows.first, [
      'ck:1_a',
      'ck:${CustomKeysNotifier.defaultInterruptButtonId.substring(3)}',
    ]);
    expect(s.rows[1], CustomKeyRows.standardRow1);
    expect(s.rows[2], CustomKeyRows.standardRow2);
  });

  test('layout without rows keeps ^C unplaced', () async {
    SharedPreferences.setMockInitialValues({
      CustomKeysNotifier.buttonsKey: jsonEncode([]),
      CustomKeysNotifier.rowsKey: jsonEncode(<List<String>>[]),
      CustomKeysNotifier.bspaceMigrationKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    expect(s.buttons.single.id, CustomKeysNotifier.defaultInterruptButtonId);
    expect(s.rows, isEmpty);
  });

  test('deleted ^C stays deleted on next launch', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    final s = await loadState(first);
    final button = s.buttons.singleWhere(
      (b) => b.id == CustomKeysNotifier.defaultInterruptButtonId,
    );
    first.read(customKeysProvider.notifier).deleteButton(button.id);
    first.dispose();
    await pumpEventQueue();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    final reloaded = await loadState(second);

    expect(
      reloaded.buttons.where(
        (b) => b.id == CustomKeysNotifier.defaultInterruptButtonId,
      ),
      isEmpty,
    );
    expect(reloaded.rows.first, isEmpty);
  });
}
