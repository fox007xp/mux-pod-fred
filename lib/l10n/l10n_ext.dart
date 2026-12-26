import 'package:flutter/widgets.dart';

import 'app_localizations.dart';

/// 通过 `context.l10n.keyName` 访问本地化文案的扩展。
///
/// 用法：
/// ```dart
/// Text(context.l10n.settingsLanguage)
/// ```
///
/// 由于配置了 `nullable-getter: false`，`AppLocalizations.of(context)`
/// 返回非空对象，无需加 `!`。
extension L10nX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}
