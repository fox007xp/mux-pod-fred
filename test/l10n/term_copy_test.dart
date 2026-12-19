import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// 终端里的提示文案：三种语言都要表达同一件事（键集合一致由
/// arb_consistency_test 校验，这里校验内容）。
void main() {
  const locales = ['en', 'ja', 'zh'];

  test('Cmd 输入框提示同时说明"执行"按钮和 Ctrl/Cmd+Enter 两种发送方式', () {
    for (final locale in locales) {
      final l10n = lookupAppLocalizations(Locale(locale));
      final hint = l10n.termCommandHint;
      expect(hint, contains(l10n.termExecute), reason: locale);
      expect(hint, contains('Ctrl/Cmd+Enter'), reason: locale);
    }
  });

  test('手势说明正文是五行，每个手势一行', () {
    for (final locale in locales) {
      final l10n = lookupAppLocalizations(Locale(locale));
      final lines = l10n.termGestureGuideBody.split('\n');
      expect(lines, hasLength(5), reason: locale);
      expect(
        lines.where((line) => line.trim().isEmpty),
        isEmpty,
        reason: locale,
      );
    }
  });
}
