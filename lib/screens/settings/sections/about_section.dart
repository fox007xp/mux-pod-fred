import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../features/updater/updater.dart';
import '../../../services/version_info.dart';
import '../../../utils/external_links.dart';
import '../licenses_screen.dart';
import '../search/settings_search_item.dart';
import '../settings_category.dart';

/// 关于（About）分类（平铺列表，无分组标题）。
class AboutSection extends ConsumerWidget {
  const AboutSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: const ValueKey('version'),
          leading: const Icon(Icons.info),
          title: Text(l10n.settingsVersion),
          subtitle: Text(VersionInfo.version),
        ),
        ListTile(
          key: const ValueKey('sourceCode'),
          leading: const Icon(Icons.code),
          title: Text(l10n.settingsSourceCode),
          subtitle: const Text('github.com/fox007xp/mux-pod-fred'),
          onTap: () {
            // 🤝#5：启动外部链接最小化委托给工具函数（launchExternalUri）
            // （固定 URL 的 Uri.parse 仍保留在对应位置、M2）。
            launchExternalUri(
              Uri.parse('https://github.com/fox007xp/mux-pod-fred'),
            );
          },
        ),
        ListTile(
          key: const ValueKey('licenses'),
          leading: const Icon(Icons.description),
          title: Text(l10n.settingsLicenses),
          subtitle: Text(l10n.settingsLicensesDescription),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const LicensesScreen()),
            );
          },
        ),
        const UpdateSettingsTile(key: ValueKey('softwareUpdate')),
      ],
    );
  }
}

/// 关于分组的搜索 descriptor（共 3 项，平铺）。
///
/// 因平铺展示 groupLabel 为 null。版本号为动态值，不放入搜索语料；
/// 当前值由 subtitle 显示（DR-11）。
final List<SettingsSearchItem> aboutSearchDescriptors = [
  SettingsSearchItem(
    category: SettingsCategory.about,
    orderInCategory: 0,
    id: 'version',
    title: (l10n) => l10n.settingsVersion,
    icon: Icons.info,
  ),
  SettingsSearchItem(
    category: SettingsCategory.about,
    orderInCategory: 1,
    id: 'sourceCode',
    title: (l10n) => l10n.settingsSourceCode,
    icon: Icons.code,
  ),
  SettingsSearchItem(
    category: SettingsCategory.about,
    orderInCategory: 2,
    id: 'licenses',
    title: (l10n) => l10n.settingsLicenses,
    description: (l10n) => l10n.settingsLicensesDescription,
    icon: Icons.description,
  ),
  ...updaterSearchDescriptors(order: 3),
];
