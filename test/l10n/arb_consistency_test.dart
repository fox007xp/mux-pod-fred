import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 三个语言包（en / ja / zh）的键集合与占位符必须一致。
void main() {
  const arbDir = 'lib/l10n';
  const locales = ['en', 'ja', 'zh'];
  const newKeys = [
    'languageChinese',
    'termVoiceInput',
    'termVoiceListening',
    'termVoiceUnavailable',
    'termVoiceError',
  ];

  Map<String, dynamic> load(String locale) {
    final file = File('$arbDir/app_$locale.arb');
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  }

  Set<String> keysOf(Map<String, dynamic> arb) =>
      arb.keys.where((k) => !k.startsWith('@')).toSet();

  // `{name}` 与 `{count, plural, ...}` 都取 `{` 后的标识符。
  Set<String> placeholdersOf(Object? value) => RegExp(
    r'\{(\w+)\s*[,}]',
  ).allMatches(value as String).map((m) => m.group(1)!).toSet();

  test('all locales define the same keys as English', () {
    final en = keysOf(load('en'));
    for (final locale in locales.skip(1)) {
      expect(
        keysOf(load(locale)),
        en,
        reason: 'app_$locale.arb key set differs from app_en.arb',
      );
    }
  });

  test('placeholders match English in every locale', () {
    final en = load('en');
    for (final locale in locales.skip(1)) {
      final arb = load(locale);
      for (final key in keysOf(en)) {
        expect(
          placeholdersOf(arb[key]),
          placeholdersOf(en[key]),
          reason: 'app_$locale.arb: placeholders of "$key" differ from English',
        );
      }
    }
  });

  test('voice and language keys exist in every locale', () {
    for (final locale in locales) {
      final arb = load(locale);
      for (final key in newKeys) {
        expect(
          arb[key],
          isA<String>(),
          reason: 'app_$locale.arb is missing "$key"',
        );
      }
    }
  });

  test(
    'zh: languageSystem and languageSystemDescription are not identical',
    () {
      final zh = load('zh');
      expect(zh['languageSystem'], isNot(zh['languageSystemDescription']));
    },
  );
}
