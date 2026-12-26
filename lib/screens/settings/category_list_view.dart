import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';
import 'category_detail_screen.dart';
import 'search/settings_search_content_switcher.dart';
import 'widgets/settings_search_field.dart';
import 'widgets/settings_app_bar_title.dart';

/// 手机（<600dp）分类列表页面。
///
/// 在 SliverAppBar（floating/pinned/expandedHeight 100、Surface 0.95）正下方
/// 用 SliverPersistentHeader(pinned) 固定搜索框（R-8）。
/// 查询非空时用搜索结果视图替换列表内容。
class SettingsCategoryListView extends StatelessWidget {
  const SettingsCategoryListView({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            pinned: true,
            expandedHeight: 100,
            backgroundColor: colorScheme.surface.withValues(alpha: 0.95),
            surfaceTintColor: Colors.transparent,
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsets.only(left: 24, bottom: 16),
              title: SettingsAppBarTitle(text: l10n.settingsTitle),
            ),
          ),
          // 搜索框（固定置顶，查询为空时也常驻）
          SliverPersistentHeader(
            pinned: true,
            delegate: _SearchFieldHeaderDelegate(
              child: const SettingsSearchField(),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(0, 0, 0, 100),
            sliver: SliverToBoxAdapter(
              child: SettingsSearchContentSwitcher(
                onResultTap: (context, item) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      // 打开详情，并滚动到搜索结果对应的项（item.id）
                      builder: (_) => SettingsCategoryDetailScreen(
                        category: item.category,
                        initialItemId: item.id,
                      ),
                    ),
                  );
                },
                onCategorySelected: (category) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          SettingsCategoryDetailScreen(category: category),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 搜索框固定吸顶 Header 的 Delegate。
///
/// 高度取实测值（TextField kMinInteractiveDimension 48 + padding 16 = 64）。
/// 若 min/max 不相等，pinned header 的 paintExtent 与 layoutExtent 会
/// 不一致导致 SliverGeometry 断言失败，因此与真实高度保持一致。
class _SearchFieldHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;

  const _SearchFieldHeaderDelegate({required this.child});

  @override
  double get minExtent => _kSearchHeaderHeight;

  @override
  double get maxExtent => _kSearchHeaderHeight;

  static const double _kSearchHeaderHeight = 64;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  bool shouldRebuild(covariant _SearchFieldHeaderDelegate oldDelegate) =>
      child != oldDelegate.child;
}
