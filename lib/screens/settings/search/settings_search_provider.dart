import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_lookup.dart';
import '../../../providers/settings_provider.dart';
import '../sections/about_section.dart';
import '../sections/behavior_section.dart';
import '../sections/connection_section.dart';
import '../sections/display_section.dart';
import '../settings_category.dart';
import 'settings_search_item.dart';

/// 设置搜索索引。
///
/// 固定持有 [AppLocalizations] 的中文（zh）与英文（en）两套文案（M-2），
/// 不随 `language` 取值（`'system'` / `'zh'` / `'en'`）变化：
/// `current` 为当前生效语言，`other` 为另一种语言，支持跨语言搜索。
class SettingsSearchIndex {
  const SettingsSearchIndex({
    required this.items,
    required this.current,
    required this.other,
  });

  /// 全部 40 项的 descriptor（按分类顺序 = [SettingsCategory] enum 顺序连接）。
  final List<SettingsSearchItem> items;

  /// 当前 locale 的 [AppLocalizations]（'system' 按设备 locale 解析）。
  final AppLocalizations current;

  /// 另一种语言文案（zh ⇄ en）。
  final AppLocalizations other;
}

/// 搜索索引 Provider。
///
/// **只** watch `settingsProvider.language`（M-5：开关或取值变化时
/// 不重建）。索引只在切换语言时构建一次，
/// 保证《每次按键都不重新解析 l10n》。
/// 由语言设置和系统区域语言代码决定搜索索引的 current / other 语言（zh ⇄ en 对照）。
({AppLocalizations current, AppLocalizations other}) settingsSearchLocales(
  String language,
  String systemLanguageCode,
) {
  final code = language == 'system' ? systemLanguageCode : language;
  return (
    current: code == 'zh' ? l10nForLanguage('zh') : l10nForLanguage('en'),
    other: code == 'zh' ? l10nForLanguage('en') : l10nForLanguage('zh'),
  );
}

final settingsSearchIndexProvider = Provider<SettingsSearchIndex>((ref) {
  final language = ref.watch(settingsProvider.select((s) => s.language));
  final locales = settingsSearchLocales(
    language,
    PlatformDispatcher.instance.locale.languageCode,
  );
  return SettingsSearchIndex(
    items: [
      ...displaySearchDescriptors,
      ...behaviorSearchDescriptors,
      ...connectionSearchDescriptors,
      ...aboutSearchDescriptors,
    ],
    current: locales.current,
    other: locales.other,
  );
});

/// 搜索查询 Notifier（非 autoDispose → 跨标签切换与详情 push 保持）。
///
/// 与 connections 的 `ConnectionSearchNotifier` 同型（Pattern Map）。
class SettingsSearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;

  void clear() => state = '';
}

final settingsSearchProvider = NotifierProvider<SettingsSearchNotifier, String>(
  SettingsSearchNotifier.new,
);

/// 搜索命中（条目 + 在当前 locale 下是否匹配）。
class SettingsSearchHit {
  const SettingsSearchHit({
    required this.item,
    required this.matchedInCurrentLocale,
  });

  final SettingsSearchItem item;

  /// 是否在当前 locale 的标签集合中命中（排序第一关键字、M-1）。
  final bool matchedInCurrentLocale;
}

/// 过滤后的搜索结果 Provider。
///
/// 用 `query.trim().toLowerCase()` 的 contains 对 36 项做线性扫描（O(n)）。
/// 命中范围是 title / description / 分类名 / 分组名 / 值标签的
/// en、zh 两种解析。排序：
/// ①当前 locale 命中优先 → ②分类顺序（enum 顺序）→ ③分类内 order。
/// 空查询和纯空白返回空列表（保持列表展示）。
final filteredSettingsProvider = Provider<List<SettingsSearchHit>>((ref) {
  final query = ref.watch(settingsSearchProvider).trim().toLowerCase();
  if (query.isEmpty) return const [];
  final index = ref.watch(settingsSearchIndexProvider);

  final hits = <SettingsSearchHit>[];
  for (final item in index.items) {
    final inCurrent = _matchesQuery(item, index.current, query);
    final inOther = _matchesQuery(item, index.other, query);
    if (inCurrent || inOther) {
      hits.add(
        SettingsSearchHit(item: item, matchedInCurrentLocale: inCurrent),
      );
    }
  }
  hits.sort((a, b) {
    if (a.matchedInCurrentLocale != b.matchedInCurrentLocale) {
      return a.matchedInCurrentLocale ? -1 : 1;
    }
    final cat = a.item.category.index.compareTo(b.item.category.index);
    if (cat != 0) return cat;
    return a.item.orderInCategory.compareTo(b.item.orderInCategory);
  });
  return hits;
});

/// [query]（小写）是否被 [item] 的任一标签集合 contains 命中。
///
/// 范围：title / description / 所属分类名 / 分组名 / 值标签（§4.1）。
/// 不含动态的当前值（subtitle）（DR-11、critic H2）。
bool _matchesQuery(
  SettingsSearchItem item,
  AppLocalizations l10n,
  String query,
) {
  bool contains(String? text) =>
      text != null && text.toLowerCase().contains(query);
  if (contains(item.title(l10n))) return true;
  if (contains(item.description?.call(l10n))) return true;
  if (contains(item.category.labelKey(l10n))) return true;
  if (contains(item.groupLabel?.call(l10n))) return true;
  for (final label in item.valueLabels) {
    if (contains(label(l10n))) return true;
  }
  return false;
}
