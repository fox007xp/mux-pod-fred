import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../categories/settings_category_list.dart';
import '../settings_category.dart';
import 'settings_search_item.dart';
import 'settings_search_provider.dart';
import 'settings_search_results_view.dart';

/// 查询非空时显示搜索结果视图，为空时显示分类列表的切换组件。
///
/// 手机列表（SliverToBoxAdapter）与平板左侧面板（Column 内）
/// 共用。点击时的行为通过回调从外部注入：
/// - [onResultTap]：点击搜索结果条目（手机=push / 平板=select+clear）
/// - [onCategorySelected]：点击分类列表项（手机=push / 平板=select）
class SettingsSearchContentSwitcher extends ConsumerWidget {
  final void Function(BuildContext context, SettingsSearchItem item)
  onResultTap;
  final ValueChanged<SettingsCategory> onCategorySelected;

  const SettingsSearchContentSwitcher({
    super.key,
    required this.onResultTap,
    required this.onCategorySelected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(settingsSearchProvider).trim();
    if (query.isNotEmpty) {
      return SettingsSearchResultsView(onResultTap: onResultTap);
    }
    return SettingsCategoryList(onCategorySelected: onCategorySelected);
  }
}
