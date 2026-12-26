import 'dart:ui';

import 'package:flutter/widgets.dart';

import 'app_localizations.dart';

/// 根据语言设置字符串解析 [AppLocalizations]。
///
/// [language] 取值为 settingsProvider 的 `language` 设置
/// （`'system'` / `'zh'` / `'en'`）。
/// `'system'` 使用设备区域语言；未支持的代码回退到英文，不抛异常。
AppLocalizations l10nForLanguage(String language) {
  final locale = language == 'system'
      ? PlatformDispatcher.instance.locale
      : Locale(language);
  try {
    return lookupAppLocalizations(locale);
  } on FlutterError {
    // 未支持的语言回退到英文。
    return lookupAppLocalizations(const Locale('en'));
  }
}

/// 供无法读取 settingsProvider 的纯 Dart / service 层使用的语言缓存。
///
/// [setCachedLanguage] 在 settingsProvider 加载或修改语言时调用；
/// 未设置时按 `'system'`（设备语言）处理。
String? _cachedLanguage;

/// 将语言设置写入缓存（传 null 清除）。
void setCachedLanguage(String? language) => _cachedLanguage = language;

/// 按缓存的语言设置解析 [AppLocalizations]，无副作用，可在单测中安全使用。
AppLocalizations lookupL10n() => l10nForLanguage(_cachedLanguage ?? 'system');
