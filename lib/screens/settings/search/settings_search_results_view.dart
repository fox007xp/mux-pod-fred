import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../settings_category.dart';
import 'settings_search_item.dart';
import 'settings_search_provider.dart';
import '../widgets/settings_section_header.dart';

/// 搜索结果视图。
///
/// 查询非空时，替代列表（分类 ListTile）显示。
/// - 按分类分组：分类名标题（Semantics heading 在 P3-C10 中添加）
///   下方显示命中的 [SettingsSearchItem] 的 ListTile
/// - 条目：标题 = 条目名 / subtitle = 所属分类与分组名 /
///   leading = 复用对应条目的图标（DR-12，设计 §4.4）
/// - 空状态：settingsNoResults + settingsNoResultsHint + 清除按钮
/// - 点击结果：手机 = push 到分类详情（保留查询）/
///   平板 = 选中分类 + 清除查询（§L2-2）
class SettingsSearchResultsView extends ConsumerWidget {
  /// 点击结果条目时的回调。
  ///
  /// 手机：push 到分类详情页 / 平板：选中分类 +
  /// 清除查询。是否保留查询也由回调侧控制。
  final void Function(BuildContext context, SettingsSearchItem item)
  onResultTap;

  const SettingsSearchResultsView({super.key, required this.onResultTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hits = ref.watch(filteredSettingsProvider);
    if (hits.isEmpty) {
      return _EmptyResults(
        onClear: () => ref.read(settingsSearchProvider.notifier).clear(),
      );
    }

    // 按分类分组（结果在 filtered 中已按分类排序）。
    final grouped = <SettingsCategory, List<SettingsSearchHit>>{};
    for (final hit in hits) {
      grouped.putIfAbsent(hit.item.category, () => []).add(hit);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            l10n.settingsSearchResults,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        for (final entry in grouped.entries) ...[
          // 分组标题 = 分类名（Semantics heading 在 P3-C10）
          SettingsSectionHeader(title: entry.key.labelKey(l10n)),
          for (final hit in entry.value)
            ListTile(
              leading: Icon(
                hit.item.icon,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              title: Text(hit.item.title(l10n)),
              subtitle: Text(
                hit.item.groupLabel?.call(l10n) ?? entry.key.labelKey(l10n),
              ),
              onTap: () => onResultTap(context, hit.item),
            ),
        ],
      ],
    );
  }
}

/// 空结果（查询存在但无匹配）。
class _EmptyResults extends StatelessWidget {
  final VoidCallback onClear;

  const _EmptyResults({required this.onClear});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.search_off,
            size: 40,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            l10n.settingsNoResults,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            l10n.settingsNoResultsHint,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: OutlinedButton.icon(
              onPressed: onClear,
              icon: const Icon(Icons.clear, size: 16),
              label: Text(l10n.settingsClearSearch),
            ),
          ),
        ],
      ),
    );
  }
}
