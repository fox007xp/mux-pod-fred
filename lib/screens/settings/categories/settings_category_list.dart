import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../settings_category.dart';

/// 分类 ListTile 列表。
///
/// 手机列表（SettingsCategoryListView）和平板左侧 pane
/// （SettingsMasterDetailView）共用。点击后的行为由
/// [onCategorySelected] 从外部注入（push / Notifier select）。
/// 不 watch settingsProvider（D8/M2）。
class SettingsCategoryList extends StatelessWidget {
  final ValueChanged<SettingsCategory> onCategorySelected;

  const SettingsCategoryList({super.key, required this.onCategorySelected});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // 只有 4 个分类，用 Column 列出。手机列表由 CustomScrollView 负责
    // 滚动，平板左侧 pane 用固有高度即可容纳
    // （把 ListView 嵌套进 SliverList 会变成 unbounded）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final category in SettingsCategory.values)
          ListTile(
            leading: Icon(category.icon),
            title: Text(category.labelKey(l10n)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onCategorySelected(category),
          ),
      ],
    );
  }
}
