import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../sections/about_section.dart';
import '../sections/behavior_section.dart';
import '../sections/connection_section.dart';
import '../sections/display_section.dart';
import '../settings_category.dart';
import '../widgets/settings_section_header.dart';

/// 分类内容（平板右侧 IndexedStack 子项与手机详情 push 页面共用）。
///
/// 顶部放分类名标题（语义 heading 在 P1-C4 补充），下方展示对应设置分组。
/// Behavior 与 About 为扁平结构。
class SettingsCategoryBody extends ConsumerWidget {
  final SettingsCategory category;

  const SettingsCategoryBody({super.key, required this.category});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return ListView(
      key: const Key('settingsScrollArea'),
      padding: const EdgeInsets.only(bottom: 100),
      children: [
        SettingsSectionHeader(title: category.labelKey(l10n)),
        switch (category) {
          SettingsCategory.display => const DisplaySection(),
          SettingsCategory.behavior => const BehaviorSection(),
          SettingsCategory.connection => const ConnectionSection(),
          SettingsCategory.about => const AboutSection(),
        },
      ],
    );
  }
}
