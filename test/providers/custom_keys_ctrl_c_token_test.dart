// ^C 标准键：新装在修饰键行紧跟 CTRL；旧布局一次性补上；用户挪走后不再补回。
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fresh install puts ^C right after CTRL in the modifier row', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    expect(s.buttons, isEmpty);
    expect(s.rows[0], isEmpty);
    expect(s.rows[1], CustomKeyRows.standardRow1);
    expect(s.rows[1].indexOf('ctrl_c'), s.rows[1].indexOf('ctrl') + 1);
  });

  test('existing layout gets ^C once, after CTRL', () async {
    SharedPreferences.setMockInitialValues({
      CustomKeysNotifier.rowsKey: jsonEncode([
        <String>[],
        [
          'esc',
          'tab',
          'ctrl',
          'alt',
          'shift',
          'enter',
          'senter',
          'slash',
          'dash',
          'bspace',
        ],
        CustomKeyRows.standardRow2,
      ]),
      CustomKeysNotifier.bspaceMigrationKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    expect(s.rows[1], CustomKeyRows.standardRow1);
    expect(s.rows[2], CustomKeyRows.standardRow2);
  });

  test('layout without CTRL is left untouched', () async {
    SharedPreferences.setMockInitialValues({
      CustomKeysNotifier.rowsKey: jsonEncode([
        <String>[],
        ['esc', 'tab'],
        ['left', 'right'],
      ]),
      CustomKeysNotifier.bspaceMigrationKey: true,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final s = await loadState(container);

    expect(s.rows.any((row) => row.contains('ctrl_c')), isFalse);
  });

  test('^C moved to the shelf stays there on next launch', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    await loadState(first);
    first
        .read(customKeysProvider.notifier)
        .placeToken('ctrl_c', toRow: CustomKeyRows.shelfRow, toIndex: 0);
    first.dispose();
    await pumpEventQueue();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    final reloaded = await loadState(second);

    expect(reloaded.rows.any((row) => row.contains('ctrl_c')), isFalse);
    expect(reloaded.unusedTokens(), contains('ctrl_c'));
  });
}
