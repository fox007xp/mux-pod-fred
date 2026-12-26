import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n_ext.dart';
import 'categories/settings_category_body.dart';
import 'category_detail_screen.dart' show revealSettingsItem;
import 'search/settings_search_content_switcher.dart';
import 'widgets/settings_search_field.dart';
import 'search/settings_search_provider.dart';
import 'settings_category.dart';
import 'widgets/settings_app_bar_title.dart';

/// 平板（>=600dp）的列表 / 详情双栏。
///
/// 左栏宽 280: 搜索框（固定在 Column 顶部）+ 分类列表。
/// 查询非空时把左栏内的列表替换为搜索结果，右栏保持
/// 所选分类的详情（§4.4）。点击切换右栏
/// （不发生 push = 不显示返回按钮）。右栏通过 IndexedStack
/// 保留各分类的滚动位置。
class SettingsMasterDetailView extends ConsumerStatefulWidget {
  const SettingsMasterDetailView({super.key});

  @override
  ConsumerState<SettingsMasterDetailView> createState() =>
      _SettingsMasterDetailViewState();
}

class _SettingsMasterDetailViewState
    extends ConsumerState<SettingsMasterDetailView> {
  /// 右侧各分类内容的 key：点搜索结果后从这里取对应分类的 context 去定位。
  final Map<SettingsCategory, GlobalKey> _bodyKeys = {
    for (final category in SettingsCategory.values) category: GlobalKey(),
  };

  /// 选中右侧分类；[itemId] 非空时（点的是搜索结果）再滚动到该分类里的这一项。
  void _selectCategory(SettingsCategory category, {String? itemId}) {
    ref.read(settingsCategoryProvider.notifier).select(category);
    if (itemId == null) return;
    // 切换后的布局完成才有可用的位置，所以放到下一帧之后执行
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final body = _bodyKeys[category]?.currentContext;
      if (body != null) revealSettingsItem(body, itemId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(settingsCategoryProvider);
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: SettingsAppBarTitle(text: l10n.settingsTitle)),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 280,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SettingsSearchField(),
                // 左栏高度固定（Expanded），因此搜索结果命中很多时也要
                // 可滚动，避免 overflow（#T-1）。
                Expanded(
                  child: SingleChildScrollView(
                    child: SettingsSearchContentSwitcher(
                      onResultTap: (context, item) {
                        // 平板: 选择分类 + clear 查询（§4.4）
                        _selectCategory(item.category, itemId: item.id);
                        ref.read(settingsSearchProvider.notifier).clear();
                      },
                      onCategorySelected: (category) =>
                          _selectCategory(category),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: IndexedStack(
              index: selected.index,
              children: [
                for (final category in SettingsCategory.values)
                  SettingsCategoryBody(
                    key: _bodyKeys[category],
                    category: category,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
